FROM python:3-alpine

RUN apk add --no-cache nodejs npm

RUN npm install -g n8n@2.16.1

RUN mkdir -p /usr/local/lib/node_modules/@n8n/task-runner-python

ADD https://raw.githubusercontent.com/n8n-io/n8n/n8n%402.16.1/packages/%40n8n/task-runner-python/pyproject.toml \
    /usr/local/lib/node_modules/@n8n/task-runner-python/pyproject.toml

RUN python3 -m venv /usr/local/lib/node_modules/@n8n/task-runner-python/.venv && \
    /usr/local/lib/node_modules/@n8n/task-runner-python/.venv/bin/pip install --no-cache-dir "websockets>=15.0.1"

RUN apk add --no-cache git && \
    git clone --depth 1 --branch "n8n@2.16.1" \
        --filter=blob:none --sparse \
        https://github.com/n8n-io/n8n.git /tmp/n8n-src && \
    cd /tmp/n8n-src && \
    git sparse-checkout set "packages/@n8n/task-runner-python/src" && \
    cp -r packages/@n8n/task-runner-python/src \
        /usr/local/lib/node_modules/@n8n/task-runner-python/ && \
    rm -rf /tmp/n8n-src && \
    apk del git

RUN addgroup -S node && \
    adduser -S -G node -h /home/node node && \
    mkdir -p /home/node/.n8n && \
    chown -R node:node /home/node

USER node

ENTRYPOINT ["n8n"]
