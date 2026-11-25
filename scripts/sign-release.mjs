#!/usr/bin/env node
/**
 * Apex Release Manifest Generator & Ed25519 Signer
 *
 * Uses the exact canonical field layout verified by Fastify backend and Flutter Desktop:
 *   platform=<p>\nversion=<v>\nminRequiredVersion=<m>\nseverity=<s>\nlockAfterUtc=<iso|''>\ndownloadUrl=<u>\nsha256=<lowerhex>
 *
 * Usage:
 *   node scripts/sign-release.mjs --keygen
 *   node scripts/sign-release.mjs --file installer/output/ApexSetup-1.0.1.exe \
 *     --version 1.0.1 --severity CRITICAL --grace-hours 72 \
 *     --url https://github.com/org/apex/releases/download/v1.0.1/ApexSetup-1.0.1.exe \
 *     --out installer/output/manifest.json
 */
import crypto from 'crypto';
import fs from 'fs';
import path from 'path';

function parseArgs(argv) {
  const args = {};
  for (let i = 0; i < argv.length; i += 1) {
    const token = argv[i];
    if (!token.startsWith('--')) continue;
    const key = token.slice(2);
    const next = argv[i + 1];
    if (!next || (next.startsWith('--') && !next.startsWith('---'))) {
      args[key] = true;
    } else {
      args[key] = next;
      i += 1;
    }
  }
  return args;
}

export function buildCanonicalPayload(data) {
  return [
    `platform=${data.platform}`,
    `version=${data.version}`,
    `minRequiredVersion=${data.minRequiredVersion}`,
    `severity=${data.severity}`,
    `lockAfterUtc=${data.lockAfterUtc ?? ''}`,
    `downloadUrl=${data.downloadUrl}`,
    `sha256=${data.sha256.toLowerCase()}`,
  ].join('\n');
}

function normalizePrivateKeyPem(raw) {
  const unescaped = raw.replace(/\\n/g, '\n').trim();
  if (unescaped.includes('BEGIN PRIVATE KEY')) {
    return unescaped;
  }
  throw new Error('Private key must be PKCS8 PEM format.');
}

function spkiPublicKeyToRawBase64(pubKeyObj) {
  const spkiDer = pubKeyObj.export({ type: 'spki', format: 'der' });
  // Ed25519 SPKI DER always ends with the raw 32-byte public key.
  return spkiDer.subarray(-32).toString('base64');
}

function rawBase64ToSpkiPublicKey(rawB64) {
  const raw = Buffer.from(rawB64.trim(), 'base64');
  if (raw.length !== 32) {
    throw new Error(`Expected 32-byte raw Ed25519 public key, got ${raw.length} bytes.`);
  }
  // X.509 SPKI DER header for OID 1.3.101.112 (id-Ed25519)
  const spkiPrefix = Buffer.from('302a300506032b6570032100', 'hex');
  return crypto.createPublicKey({
    key: Buffer.concat([spkiPrefix, raw]),
    format: 'der',
    type: 'spki',
  });
}

function sha256File(filePath) {
  const hash = crypto.createHash('sha256');
  const buf = fs.readFileSync(filePath);
  hash.update(buf);
  return hash.digest('hex').toLowerCase();
}

async function main() {
  const args = parseArgs(process.argv.slice(2));

  if (args.keygen) {
    const { publicKey, privateKey } = crypto.generateKeyPairSync('ed25519');
    const privPem = privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();
    const pubPem = publicKey.export({ type: 'spki', format: 'pem' }).toString();
    const rawPubBase64 = spkiPublicKeyToRawBase64(publicKey);

    console.log('=== APEX ED25519 RELEASE SIGNING KEYPAIR ===');
    console.log('\n1) Store PRIVATE key in GitHub Secrets & backend APEX_RELEASE_PRIVATE_KEY:');
    console.log(privPem.replace(/\n/g, '\\n'));
    console.log('\n2) Pass RAW 32-byte PUBLIC key to Flutter build (--dart-define=APEX_RELEASE_PUBLIC_KEY=...):');
    console.log(rawPubBase64);
    console.log('\n3) SPKI PUBLIC PEM (optional verification reference):');
    console.log(pubPem.trim());
    return;
  }

  if (args.verify) {
    const manifest = JSON.parse(fs.readFileSync(String(args.manifest), 'utf8'));
    const pubInput = String(args['public-key'] || process.env.APEX_RELEASE_PUBLIC_KEY || '');
    if (!pubInput) {
      throw new Error('Provide --public-key <base64|pem> or APEX_RELEASE_PUBLIC_KEY to verify.');
    }
    const pubKey = pubInput.includes('BEGIN PUBLIC KEY')
      ? crypto.createPublicKey(pubInput.replace(/\\n/g, '\n'))
      : rawBase64ToSpkiPublicKey(pubInput);
    const payload = Buffer.from(buildCanonicalPayload(manifest), 'utf8');
    const ok = crypto.verify(null, payload, pubKey, Buffer.from(manifest.signature, 'base64'));
    if (!ok) {
      console.error('Signature verification FAILED.');
      process.exit(1);
    }
    console.log(`Signature verification PASSED for ${manifest.platform} v${manifest.version}`);
    return;
  }

  const filePath = args.file ? path.resolve(String(args.file)) : null;
  const version = String(args.version || '').trim();
  const minRequiredVersion = String(args['min-required'] || version).trim();
  const platform = String(args.platform || 'windows').trim().toLowerCase();
  const severity = String(args.severity || 'RECOMMENDED').trim().toUpperCase();
  const graceHours = Number(args['grace-hours'] ?? 72);
  const downloadUrl = String(args.url || '').trim();
  const releaseNotes = args.notes ? String(args.notes) : '';

  if (!filePath || !fs.existsSync(filePath)) {
    throw new Error('Missing or non-existent installer --file path.');
  }
  if (!version || !downloadUrl) {
    throw new Error('--version and --url are required.');
  }

  const privKeyRaw =
    process.env[String(args['private-key-env'] || 'APEX_RELEASE_PRIVATE_KEY')] || '';
  if (!privKeyRaw) {
    throw new Error('Signing private key not found in environment (APEX_RELEASE_PRIVATE_KEY).');
  }
  const privateKeyPem = normalizePrivateKeyPem(privKeyRaw);

  const sha256 = sha256File(filePath);
  const now = new Date();
  const lockAfterUtc =
    args['lock-after-utc']
      ? String(args['lock-after-utc'])
      : severity === 'CRITICAL'
        ? new Date(now.getTime() + graceHours * 60 * 60 * 1000).toISOString()
        : null;

  const manifestData = {
    platform,
    version,
    minRequiredVersion,
    severity,
    graceHours,
    lockAfterUtc,
    downloadUrl,
    sha256,
    releaseNotes,
    publishedAt: now.toISOString(),
  };

  const payload = Buffer.from(buildCanonicalPayload(manifestData), 'utf8');
  const signature = crypto.sign(null, payload, privateKeyPem).toString('base64');

  const signedManifest = {
    ...manifestData,
    signature,
  };

  if (args.out) {
    fs.mkdirSync(path.dirname(path.resolve(String(args.out))), { recursive: true });
    fs.writeFileSync(String(args.out), JSON.stringify(signedManifest, null, 2));
    console.log(`Wrote signed release manifest to ${args.out}`);
  } else {
    console.log(JSON.stringify(signedManifest, null, 2));
  }

  if (args['publish-url']) {
    const apiBase = String(args['publish-url']).replace(/\/+$/, '');
    const apiKey = String(args['admin-key'] || process.env.APEX_ADMIN_API_KEY || '');
    if (!apiKey) {
      throw new Error('APEX_ADMIN_API_KEY (or --admin-key) required when using --publish-url.');
    }
    const res = await fetch(`${apiBase}/api/v1/admin/releases`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${apiKey}`,
      },
      body: JSON.stringify(signedManifest),
    });
    const text = await res.text();
    if (!res.ok) {
      throw new Error(`Failed to register release on backend (${res.status}): ${text}`);
    }
    console.log(`Registered release v${version} on backend: ${text}`);
  }
}

main().catch((err) => {
  console.error(err.message || err);
  process.exit(1);
});
