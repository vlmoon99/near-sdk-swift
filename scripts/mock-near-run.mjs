// Checks that a contract imports only from `env`, then calls one exported
// method with a tiny mock of the NEAR host. This is a smoke test only: it is
// not nearcore and does not check gas or wasm preparation rules. Real checks
// belong in the sandbox tests.
//
// Usage: node scripts/mock-near-run.mjs contract.wasm method [input]
import { readFileSync } from 'node:fs';

const [file, method, inputText = ''] = process.argv.slice(2);
const module = new WebAssembly.Module(readFileSync(file));
const imports = WebAssembly.Module.imports(module).map((i) => `${i.module}.${i.name}`);
console.log(`size ${readFileSync(file).length} bytes; imports: ${imports.join(' ')}`);
if (imports.some((name) => !name.startsWith('env.'))) {
  console.error('ERROR: contract imports something outside `env`');
  process.exit(1);
}
const registers = new Map();
const logs = [];
let memory;
let returned = null;

const bytes = (ptr, len) => new Uint8Array(memory.buffer, Number(ptr), Number(len)).slice();
const text = (ptr, len) => new TextDecoder().decode(bytes(ptr, len));

const host = {
  input: (reg) => registers.set(reg, new TextEncoder().encode(inputText)),
  register_len: (reg) => (registers.has(reg) ? BigInt(registers.get(reg).length) : 2n ** 64n - 1n),
  read_register: (reg, ptr) => new Uint8Array(memory.buffer).set(registers.get(reg), Number(ptr)),
  value_return: (len, ptr) => { returned = text(ptr, len); },
  log_utf8: (len, ptr) => logs.push(text(ptr, len)),
  block_index: () => 123n,
};
// Any host function the mock does not know fails loudly instead of linking silently.
const env = new Proxy(host, {
  get: (target, key) => target[key] ?? (() => { throw new Error(`host function not mocked: ${String(key)}`); }),
});

const instance = new WebAssembly.Instance(module, { env });
memory = instance.exports.memory;
instance.exports[method]();
console.log(JSON.stringify({ method, returned, logs }));
