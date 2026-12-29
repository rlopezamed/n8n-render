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

# Repair n8n storage migration conflict
COPY <<'JS' /usr/local/bin/n8n-storage-migrate.cjs
const fs = require('node:fs');
const path = require('node:path');
const { createHash } = require('node:crypto');

const root = '/home/node/.n8n';
const old = path.join(root, 'binaryData');
const storage = path.join(root, 'storage');

let copied = 0;
let conflicts = 0;

async function hash(file) {
    const h = createHash('sha256');

    for await (const chunk of fs.createReadStream(file)) {
        h.update(chunk);
    }

    return h.digest('hex');
}

async function merge(src, dst) {
    fs.mkdirSync(dst, { recursive: true });

    for (const entry of fs.readdirSync(src, { withFileTypes: true })) {
        const from = path.join(src, entry.name);
        const to = path.join(dst, entry.name);
        const existing = fs.lstatSync(to, {
            throwIfNoEntry: false
        });

        if (entry.isDirectory()) {
            if (existing && !existing.isDirectory()) {
                throw new Error('Directory conflict: ' + to);
            }

            await merge(from, to);

        } else if (entry.isFile()) {
            if (!existing) {
                fs.copyFileSync(
                    from,
                    to,
                    fs.constants.COPYFILE_EXCL
                );

                if (await hash(from) !== await hash(to)) {
                    throw new Error('Copy verification failed: ' + to);
                }

                copied++;
            } else {
                if (!existing.isFile()) {
                    throw new Error('File type conflict: ' + to);
                }

                if (await hash(from) !== await hash(to)) {
                    conflicts++;
                    console.log('Keeping existing storage file: ' + to);
                }
            }
        } else {
            throw new Error('Unsupported file type: ' + from);
        }
    }
}

async function main() {
    if (!fs.existsSync(old) || !fs.existsSync(storage)) {
        console.log('No storage migration required.');
        return;
    }

    console.log('Migrating binary storage...');

    await merge(old, storage);

    const backup = old + '_backup_' + Date.now();

    fs.renameSync(old, backup);

    console.log('Migration completed successfully.');
    console.log('Files copied: ' + copied);
    console.log('Conflicting files: ' + conflicts);
    console.log('Backup: ' + backup);
}

main().catch(error => {
    console.error('Migration failed:', error);
    process.exitCode = 1;
});
JS

COPY --chmod=755 <<'SH' /usr/local/bin/n8n-start.sh
#!/bin/sh
set -eu

node /usr/local/bin/n8n-storage-migrate.cjs

echo "Starting n8n..."
exec /docker-entrypoint.sh "$@"
SH

ENTRYPOINT ["tini", "--", "/usr/local/bin/n8n-start.sh"]
