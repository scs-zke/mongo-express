FROM node:26.15.1-alpine3.25 AS build

# Build argument for enabling OIDC support
ARG ENABLE_OIDC=false

WORKDIR /dockerbuild
COPY . .

RUN npm install -g corepack \
    && if [ "$ENABLE_OIDC" = "true" ]; then \
       apk add --no-cache jq \
       && jq '.dependencies["express-openid-connect"] = "^2.19.2" | del(.peerDependencies["express-openid-connect"]) | del(.peerDependenciesMeta["express-openid-connect"])' package.json > package.tmp.json \
       && mv package.tmp.json package.json; \
    fi \
    && yarn install \
    && yarn build \
    && rm -rf /dockerbuild/lib/scripts \
    && yarn workspaces focus --production \
    && rm -rf /dockerbuild/.yarn/cache /dockerbuild/.yarn/unplugged /dockerbuild/.yarn/install-state.gz


FROM alpine:3.25.1

ENV NODE_ENV="production"
# "localhost" doesn't mean much in a container, so we adjust our default to the common service name "mongo" instead
# (and make sure the server listens outside the container, since "localhost" inside the container is usually difficult to access)
ENV ME_CONFIG_MONGODB_URL="mongodb://mongo:27017"
ENV ME_CONFIG_MONGODB_ENABLE_ADMIN="true"
ENV VCAP_APP_HOST="0.0.0.0"

WORKDIR /opt/mongo-express

# Install Node.js 26.15.1-r0 from Alpine packages without npm/yarn
# Must be the same node version as used for compilation
RUN apk -U upgrade --no-cache \
    && apk add --no-cache \
        nodejs=26.15.1-r0 \
        bash \
        tini

COPY --from=build /dockerbuild/build /opt/mongo-express/build/
COPY --from=build /dockerbuild/public /opt/mongo-express/public/
COPY --from=build /dockerbuild/lib /opt/mongo-express/lib/
COPY --from=build /dockerbuild/node_modules /opt/mongo-express/node_modules/
COPY --from=build /dockerbuild/app.js /opt/mongo-express/
COPY --from=build /dockerbuild/config.default.js /opt/mongo-express/
COPY --from=build /dockerbuild/package.json /opt/mongo-express/
COPY --from=build /dockerbuild/build-assets.json /opt/mongo-express/

RUN addgroup -g 1000 node \
    && adduser -u 1000 -G node -s /bin/sh -D node

USER node

HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
    CMD wget -q --spider "http://127.0.0.1:8081/status" || exit 1

EXPOSE 8081

CMD ["/sbin/tini", "--", "node", "app.js"]
