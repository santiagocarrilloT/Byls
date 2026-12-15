// Ejecuta únicamente cleanup() con Docker simulado; nunca llama al daemon.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const script = fs.readFileSync(path.join(__dirname, '../../byls-integration-v2.sh'), 'utf8');
const cleanup = script.match(/^cleanup\(\) \{[\s\S]*?^\}/m)?.[0];
assert.ok(cleanup, 'Función cleanup no encontrada');

for (const [estado, codigo, detenido] of [
  ['absent', 0, false], ['daemon-error', 1, false],
  ['present', 0, true], ['stop-error', 1, true],
]) {
  test(`limpieza: ${estado}`, () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'byls-cleanup-unit-'));
    try {
      fs.writeFileSync(path.join(dir, 'state'), estado);
      const r = spawnSync('/bin/bash', ['--noprofile', '--norc', '-c', `
        set -euo pipefail
        run_dir="$PWD"
        cid=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
        sleep() { :; }
        docker_local() {
          local state
          read -r state < state || true
          case "$1" in
            ps)
              [[ "$state" != daemon-error ]] || return 1
              [[ "$state" == absent ]] || printf '%s\\n' "$cid"
              ;;
            stop)
              : > stopped
              [[ "$state" != stop-error ]] || return 1
              printf 'absent\\n' > state
              ;;
            *) return 99 ;;
          esac
        }
        ${cleanup}
        cleanup
      `], { cwd: dir, env: { PATH: '/usr/bin:/bin' }, encoding: 'utf8' });
      assert.equal(r.status, codigo, r.stderr);
      assert.equal(fs.existsSync(path.join(dir, 'stopped')), detenido);
      if (estado === 'daemon-error') assert.match(r.stderr, /NO comprobada/);
      if (estado === 'stop-error') assert.match(r.stderr, /aún presente/);
    } finally {
      fs.rmSync(dir, { recursive: true }); // Solo el directorio de esta fixture.
    }
  });
}
