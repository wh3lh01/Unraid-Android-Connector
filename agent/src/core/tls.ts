import { X509Certificate, createPrivateKey } from 'node:crypto';
import { join } from 'node:path';
import { generate } from 'selfsigned';

import { readIfExists, writeFileAtomic } from './files.ts';

export interface TlsIdentity {
  readonly key: string;
  readonly cert: string;
  /** SHA-256 of the certificate, lowercase hex. The app pins it when pairing. */
  readonly fingerprint: string;
}

const VALIDITY_YEARS = 10;

export async function loadTlsIdentity(stateDir: string): Promise<TlsIdentity> {
  const keyPath = join(stateDir, 'tls-key.pem');
  const certPath = join(stateDir, 'tls-cert.pem');
  let key = await readIfExists(keyPath);
  let cert = await readIfExists(certPath);

  // A new identity breaks every paired device, so it is never made by accident.
  if ((key === null) !== (cert === null)) {
    throw new Error(`Incomplete TLS identity in ${stateDir}: restore or remove both files`);
  }
  if (key === null || cert === null) {
    const notAfterDate = new Date();
    notAfterDate.setFullYear(notAfterDate.getFullYear() + VALIDITY_YEARS);
    const created = await generate([{ name: 'commonName', value: 'unraid-agent' }], {
      keyType: 'ec',
      curve: 'P-256',
      algorithm: 'sha256',
      notAfterDate,
      extensions: [
        { name: 'basicConstraints', cA: false, critical: true },
        { name: 'keyUsage', digitalSignature: true, critical: true },
        { name: 'extKeyUsage', serverAuth: true },
        { name: 'subjectAltName', altNames: [{ type: 2, value: 'unraid-agent' }] },
      ],
    });
    key = created.private;
    cert = created.cert;
    await writeFileAtomic(keyPath, key);
    await writeFileAtomic(certPath, cert);
  }

  const certificate = new X509Certificate(cert);
  if (!certificate.checkPrivateKey(createPrivateKey(key))) {
    throw new Error(`TLS key and certificate in ${stateDir} do not match`);
  }
  return {
    key,
    cert,
    fingerprint: certificate.fingerprint256.replaceAll(':', '').toLowerCase(),
  };
}
