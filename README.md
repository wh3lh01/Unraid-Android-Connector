# Unraid Pilot & Dashboard

Watch and operate an Unraid 7 server from an Android phone: system, array,
disks and SMART, Docker containers and VMs. A small agent runs on the server as
a plugin; the phone pairs with it by QR code and talks to it over TLS pinned to
that server's certificate.

[Português](#português) below.

## Install the plugin

On Unraid 7.0 or newer: **Plugins › Install Plugin**, paste

```
https://github.com/wh3lh01/Unraid-Android-Connector/releases/latest/download/unraid-agent.plg
```

and install. Then open **Settings › User Utilities › Unraid Agent**, choose
*View only* or *Operator*, and scan the QR code with the app (APK on the
[releases page](../../releases)).

- The agent listens on the server's main address, port 8750. Both can be
  changed on the settings page.
- Paired devices, the certificate and the audit log are kept in
  `/boot/config/plugins/unraid-agent`. Removing the plugin deletes them; phones
  then need to pair again.
- Do not export the flash share publicly: that folder holds the agent's private key.

## What it can do

| | View only | Operator |
|---|---|---|
| System, array, disks, SMART | ✓ | ✓ |
| Containers: list and live use | ✓ | ✓ |
| Containers: start, stop, restart, logs | | ✓ |
| VMs: list and live use | ✓ | ✓ |
| VMs: start, shut down, restart, pause, resume, force off | | ✓ |

Every operator action is recorded in the audit log, with its start and its
result. SMART is read with `-n standby`, so it never wakes a sleeping disk.
Editing containers, shares, files, starting the array and server power are
out of scope for now.

## Repository

- `agent/`: Node.js agent (Fastify). `npm test`, `npm run build`.
- `app/`: Flutter app, English and Portuguese. `flutter test` (needs `agent/` built).
- `contract/openapi.json`: the agent's API, checked against the code by the tests.
- `plugin/`: the `.plg` template, service script and settings page.
- `tools/build-plugin.mjs`: builds the package and the `.plg`.

Releases: push a tag like `v0.7.0`. The release workflow runs every check
first and publishes nothing if one fails. It needs these repository secrets to
sign the APK with one fixed key: `ANDROID_KEYSTORE_BASE64`,
`ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`.

---

## Português

Acompanhe e opere um servidor Unraid 7 pelo celular Android: sistema, array,
discos e SMART, containers Docker e VMs. Um agente pequeno roda no servidor
como plugin; o celular pareia por QR code e conversa com ele por TLS fixado no
certificado daquele servidor.

### Instalar o plugin

No Unraid 7.0 ou mais novo: **Plugins › Install Plugin**, cole

```
https://github.com/wh3lh01/Unraid-Android-Connector/releases/latest/download/unraid-agent.plg
```

e instale. Depois abra **Settings › User Utilities › Unraid Agent**, escolha
*Só visualizar* ou *Operador* e leia o QR code com o app (APK na
[página de releases](../../releases)).

- O agente escuta no endereço principal do servidor, porta 8750. Os dois podem
  ser trocados na página de configurações.
- Aparelhos pareados, o certificado e o log de auditoria ficam em
  `/boot/config/plugins/unraid-agent`. Remover o plugin apaga tudo isso; os
  celulares precisam parear de novo.
- Não exporte o compartilhamento do pendrive (flash) publicamente: essa pasta
  guarda a chave privada do agente.

Toda ação de operador fica no log de auditoria, com início e resultado. O SMART
é lido com `-n standby` e nunca acorda um disco em repouso. Editar containers,
shares, arquivos, iniciar o array e ligar ou desligar o servidor ficam de fora
por enquanto.
