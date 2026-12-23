# FuxiYu Web 生产镜像：发布构建的静态 dist + Node 同源入口 scripts/start.mjs。
#
# 不引入 nginx、不做通用 SPA 回退；生产入口仍是 `node scripts/start.mjs`，
# 由该进程同时提供 HTTPS 静态资源与 /api → Ctrl 代理。
# 证书只读挂载到 /app/certs，构建阶段不需要真实证书。
#
# 基础镜像可用 --build-arg NODE_IMAGE=... 指向目标机可用的镜像仓库。

ARG NODE_IMAGE=node:22-bookworm-slim

FROM ${NODE_IMAGE} AS build

WORKDIR /app

# 依赖清单先复制，利用层缓存；npm ci 严格按 lockfile 安装。
# NPM_REGISTRY 可选，供目标机使用内网/镜像源；不写入默认值。
ARG NPM_REGISTRY=
COPY package.json package-lock.json ./
RUN if [ -n "$NPM_REGISTRY" ]; then \
        npm ci --no-audit --no-fund --registry "$NPM_REGISTRY"; \
    else \
        npm ci --no-audit --no-fund; \
    fi

# 构建产物只需源码与 public/；.dockerignore 已排除秘密与本机产物。
COPY . .
RUN npm run build


FROM ${NODE_IMAGE} AS runtime

ENV NODE_ENV=production

WORKDIR /app

# 运行阶段只装 dependencies，不携带构建工具与 devDependencies。
ARG NPM_REGISTRY=
COPY package.json package-lock.json ./
RUN if [ -n "$NPM_REGISTRY" ]; then \
        npm ci --omit=dev --no-audit --no-fund --registry "$NPM_REGISTRY" \
            && npm cache clean --force; \
    else \
        npm ci --omit=dev --no-audit --no-fund \
            && npm cache clean --force; \
    fi

# 只复制生产入口需要的文件：静态产物、start.mjs 及其配置解析模块。
COPY --from=build /app/dist ./dist
COPY --from=build /app/scripts/start.mjs /app/scripts/start-config.mjs ./scripts/

EXPOSE 5173

# 自签证书是预期形态，健康检查不校验对端证书；只确认 HTTPS 首页为 200。
HEALTHCHECK --interval=15s --timeout=5s --start-period=20s --retries=6 \
    CMD node -e "require('https').get({host:'127.0.0.1',port:5173,path:'/',rejectUnauthorized:false},r=>process.exit(r.statusCode===200?0:1)).on('error',()=>process.exit(1))"

CMD ["node", "scripts/start.mjs"]
