FROM n8nio/n8n:latest

USER root

RUN mkdir -p /home/node/.n8n/nodes \
    && chown -R node:node /home/node/.n8n

USER node
WORKDIR /home/node/.n8n/nodes

RUN cat > package.json <<'JSON'
{
  "name": "n8n-custom-nodes",
  "private": true,
  "dependencies": {
    "n8n-nodes-browserless": "1.1.3",
    "n8n-nodes-docling-serve": "0.0.5",
    "n8n-nodes-pdf-lib": "0.1.6",
    "n8n-nodes-pdfco": "1.0.6"
  }
}
JSON

RUN npm install --omit=dev --legacy-peer-deps

# Repair n8n storage migration conflict at startup
COPY --chmod=755 <<'SH' /usr/local/bin/n8n-start.sh
#!/bin/sh
set -eu

OLD="/home/node/.n8n/binaryData"
NEW="/home/node/.n8n/storage"

if [ -d "$OLD" ] && [ -d "$NEW" ]; then
    echo "Storage conflict detected. Starting migration..."

    cp -an "$OLD/." "$NEW/"

    echo "Verifying migrated files..."

    (
        cd "$OLD"
        find . -type f | while IFS= read -r file; do
            if ! cmp -s "$file" "$NEW/$file"; then
                echo "Verification failed: $file"
                exit 1
            fi
        done
    )

    BACKUP="${OLD}_backup_$(date +%Y%m%d_%H%M%S)"
    test ! -e "$BACKUP"
    mv "$OLD" "$BACKUP"

    echo "Storage migration completed successfully."
    echo "Original files retained at $BACKUP"
fi

echo "Starting n8n..."
exec /docker-entrypoint.sh "$@"
SH

ENTRYPOINT ["tini", "--", "/usr/local/bin/n8n-start.sh"]
