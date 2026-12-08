import { z } from 'zod';
import { docker, sandboxCreateArguments } from './isolation.ts';
import {
  checkedFile, checkedPath, maxFileBytes, maxRepositoryBytes, maxRepositoryFiles, type RepositoryFile,
} from './task-run-bounds.ts';

// This fixed program is the only filesystem/command interface. Input is JSON on stdin,
// never command-line syntax. It runs as uid 1000 inside the networkless container.
export const sandboxProgram = `
const fs = require('node:fs/promises');
const { constants } = require('node:fs');
const { spawnSync } = require('node:child_process');
const root = '/workspace';
const maxFile = ${maxFileBytes};
const maxFiles = ${maxRepositoryFiles};
const maxBytes = ${maxRepositoryBytes};
const checkedPath = ${checkedPath.toString()};
let raw = '';
for await (const chunk of process.stdin) {
  raw += chunk;
  if (Buffer.byteLength(raw) > 400000) throw Error('Input limit');
}
const input = JSON.parse(raw);
const runtimeEnv = {
  PATH: '/opt/flutter/bin:/opt/flutter/bin/cache/dart-sdk/bin:/usr/local/bin:/usr/bin:/bin',
  HOME: '/tmp',
  TMPDIR: '/tmp',
  PLAYWRIGHT_BROWSERS_PATH: '/opt/ms-playwright',
  NODE_PATH: '/usr/local/lib/node_modules',
  PYTHONNOUSERSITE: '1',
  PYTHONDONTWRITEBYTECODE: '1',
  FLUTTER_SUPPRESS_ANALYTICS: 'true',
  CI: 'true',
  QT_QPA_PLATFORM: 'offscreen',
};
function run(command, args, timeout = 120000, extraEnv = {}) {
  const result = spawnSync(command, args, {
    cwd: root, timeout, maxBuffer: 65536, encoding: 'utf8',
    env: { ...runtimeEnv, ...extraEnv }, windowsHide: true,
  });
  if (result.error || result.signal || result.status !== 0) throw Error('Runtime operation failed');
  return { output: (result.stdout + result.stderr).slice(-6000).trim(), exitCode: 0 };
}
async function inputFile(path, extension) {
  if (extension && !extension.test(path)) throw Error('Unsupported input format');
  const filename = await target(path);
  const stat = await fs.lstat(filename);
  if (!stat.isFile() || stat.isSymbolicLink() || stat.nlink !== 1 || stat.size > maxFile) throw Error('Input file limit');
  return filename;
}
async function outputFile(path, extension) {
  if (extension && !extension.test(path)) throw Error('Unsupported output format');
  return await target(path, true);
}
function probeRuntimes() {
  const available = { node: true, docker: true, filesystem: true, security: true };
  const checks = [
    ['python', () => run('python3', ['--version'], 10000)],
    ['flutter', () => run('flutter', ['--version', '--machine'], 30000)],
    ['blender', () => run('blender', ['--background', '--python-expr', "import bpy;print(bpy.app.version_string)"], 30000)],
    ['freecad', () => run('freecadcmd', ['--help'], 30000)],
    ['inkscape', () => run('inkscape', ['--version'], 15000)],
    ['imagemagick', () => run('convert', ['-version'], 15000)],
    ['ffmpeg', () => run('ffmpeg', ['-version'], 15000)],
    ['playwright', () => run('node', ['-e',
      "const {chromium}=require('playwright');(async()=>{const b=await chromium.launch({headless:true,args:['--no-sandbox']});await b.close()})().catch(()=>process.exit(1))",
    ], 30000)],
  ];
  for (const [provider, check] of checks) {
    try { check(); available[provider] = true; } catch { available[provider] = false; }
  }
  return available;
}
async function target(path, create = false) {
  checkedPath(path);
  const segments = path.split('/');
  let directory = root;
  for (const part of segments.slice(0, -1)) {
    directory += '/' + part;
    if (create) await fs.mkdir(directory, { mode: 0o700 }).catch(e => { if (e.code !== 'EEXIST') throw e; });
    const stat = await fs.lstat(directory);
    if (!stat.isDirectory() || stat.isSymbolicLink()) throw Error('Unsafe directory');
  }
  const filename = root + '/' + path;
  try {
    const stat = await fs.lstat(filename);
    if (!stat.isFile() || stat.isSymbolicLink() || stat.nlink !== 1) throw Error('Unsafe file');
  } catch (e) { if (e.code !== 'ENOENT') throw e; }
  return filename;
}
async function list(directory = '', result = [], state = { bytes: 0, entries: 0 }) {
  for (const entry of await fs.readdir(root + (directory ? '/' + directory : ''), { withFileTypes: true })) {
    if (++state.entries > 2000) throw Error('Entry limit');
    const path = directory ? directory + '/' + entry.name : entry.name;
    checkedPath(path);
    if (entry.isDirectory()) await list(path, result, state);
    else {
      const filename = await target(path);
      const stat = await fs.lstat(filename);
      if (stat.size > maxFile) throw Error('File limit');
      state.bytes += stat.size;
      if (state.bytes > maxBytes || result.length >= maxFiles) throw Error('Repository limit');
      result.push(path);
    }
  }
  return result.sort();
}
let result;
if (input.operation === 'bootstrap') {
  const copied = spawnSync('cp', ['-R', '/opt/flutter-cache-seed/.', '/opt/flutter/bin/cache'], {
    timeout: 120000, maxBuffer: 32768,
  });
  if (copied.error || copied.signal || copied.status !== 0) throw Error('Runtime bootstrap failed');
  result = { bootstrapped: true };
} else if (input.operation === 'list') result = await list();
else if (input.operation === 'read') {
  const handle = await fs.open(await target(input.path), constants.O_RDONLY | constants.O_NOFOLLOW);
  try {
    const stat = await handle.stat();
    if (!stat.isFile() || stat.nlink !== 1 || stat.size > maxFile) throw Error('File limit');
    const bytes = Buffer.alloc(maxFile + 1);
    const { bytesRead } = await handle.read(bytes, 0, bytes.length, 0);
    if (bytesRead > maxFile) throw Error('File limit');
    result = { path: input.path, contentBase64: bytes.subarray(0, bytesRead).toString('base64'), executable: !!(stat.mode & 0o111) };
  } finally { await handle.close(); }
} else if (input.operation === 'write') {
  const bytes = Buffer.from(input.contentBase64, 'base64');
  if (bytes.length > maxFile || bytes.toString('base64') !== input.contentBase64) throw Error('File limit');
  const handle = await fs.open(await target(input.path, true), constants.O_WRONLY | constants.O_CREAT | constants.O_TRUNC | constants.O_NOFOLLOW, 0o600);
  try {
    const stat = await handle.stat();
    if (!stat.isFile() || stat.nlink !== 1) throw Error('Unsafe file');
    await handle.writeFile(bytes);
    await handle.chmod(input.executable ? 0o700 : 0o600);
  } finally { await handle.close(); }
  await list();
  result = { written: true };
} else if (input.operation === 'delete') {
  await fs.unlink(await target(input.path));
  result = { deleted: true };
} else if (input.operation === 'test') {
  if (!Array.isArray(input.paths) || !input.paths.length || input.paths.length > 20) throw Error('Test limit');
  const paths = [];
  for (const path of input.paths) {
    if (!/\\.(?:test|spec)\\.(?:js|cjs|mjs)$/.test(path)) throw Error('Only explicit Node test files are supported');
    paths.push(await target(path));
  }
  const tested = spawnSync(process.execPath, ['--test', ...paths], {
    cwd: root, timeout: 10000, maxBuffer: 32768,
    env: { PATH: '/usr/local/bin:/usr/bin:/bin', HOME: root, TMPDIR: '/tmp' },
  });
  if (tested.error || tested.signal) throw Error('Test safety limit');
  result = { passed: tested.status === 0 };
} else if (input.operation === 'runtime_probe') result = probeRuntimes();
else if (input.operation === 'runtime') {
  const { provider, action, path, paths, output } = input;
  if (provider === 'docker' && action === 'isolation_info') {
    result = { runtime: 'Docker', network: 'none', memoryMb: 3072, cpuLimit: 2, dockerSocket: false };
  } else if (provider === 'node' && action === 'run_file') {
    result = run('node', ['--disable-proto=throw', await inputFile(path, /\\.(?:js|cjs|mjs)$/)]);
  } else if (provider === 'python' && action === 'run_script') {
    result = run('python3', ['-I', await inputFile(path, /\\.py$/)]);
  } else if (provider === 'flutter' && action === 'format') {
    if (!Array.isArray(paths) || !paths.length || paths.length > 20) throw Error('File limit');
    const files = await Promise.all(paths.map(path => inputFile(path, /\\.dart$/)));
    result = run('dart', ['format', ...files]);
  } else if (provider === 'flutter' && action === 'analyze') {
    result = run('flutter', ['analyze', '--no-pub'], 120000);
  } else if (provider === 'flutter' && action === 'test') {
    result = run('flutter', ['test', '--no-pub', await inputFile(path, /\\.dart$/)], 120000);
  } else if (provider === 'blender' && action === 'inspect') {
    const file = await inputFile(path, /\\.blend$/);
    result = run('blender', ['--background', file, '--python-expr',
      "import bpy,json;print(json.dumps({'objects':[{'name':o.name,'type':o.type} for o in bpy.data.objects[:200]]}))",
    ]);
  } else if (provider === 'blender' && action === 'export_glb') {
    const file = await inputFile(path, /\\.blend$/);
    const destination = await outputFile(output, /\\.glb$/);
    result = run('blender', ['--background', file, '--python-expr',
      "import bpy,os;bpy.ops.export_scene.gltf(filepath=os.environ['CCC_OUTPUT'],export_format='GLB')",
    ], 120000, { CCC_OUTPUT: destination });
  } else if (provider === 'freecad' && (action === 'inspect' || action === 'export_step')) {
    const binary = '/usr/bin/freecadcmd';
    const file = await inputFile(path, /\\.FCStd$/i);
    const destination = action === 'export_step' ? await outputFile(output, /\\.(?:step|stp)$/i) : '';
    const macro = '/tmp/ccc-freecad.FCMacro';
    const script = action === 'inspect'
      ? "import FreeCAD,json,os;d=FreeCAD.openDocument(os.environ['CCC_INPUT']);print('CCC_RESULT:'+json.dumps([{'name':o.Name,'type':o.TypeId} for o in d.Objects[:200]]));FreeCAD.closeDocument(d.Name)"
      : "import FreeCAD,Part,os;d=FreeCAD.openDocument(os.environ['CCC_INPUT']);o=[x for x in d.Objects if hasattr(x,'Shape') and not x.Shape.isNull()];Part.export(o,os.environ['CCC_OUTPUT']);FreeCAD.closeDocument(d.Name)";
    await fs.writeFile(macro, script, { mode: 0o600 });
    try {
      result = run(binary, [macro], 120000, { CCC_INPUT: file, ...(destination ? { CCC_OUTPUT: destination } : {}) });
    } finally { await fs.unlink(macro); }
    if (action === 'inspect') {
      const line = result.output.split('\\n').find(line => line.startsWith('CCC_RESULT:'));
      if (!line) throw Error('FreeCAD produced no bounded metadata');
      result = { objects: JSON.parse(line.slice('CCC_RESULT:'.length)) };
    }
  } else if (provider === 'inkscape' && action === 'svg_to_png') {
    const file = await inputFile(path, /\\.svg$/);
    const destination = await outputFile(output, /\\.png$/);
    result = run('inkscape', [file, '--export-filename=' + destination, '--export-width=1024']);
  } else if (provider === 'imagemagick' && action === 'inspect') {
    result = run('identify', ['-format', '%m %wx%h', await inputFile(path, /\\.(?:png|jpe?g|gif|webp|tiff?|bmp)$/i)]);
  } else if (provider === 'imagemagick' && action === 'resize') {
    const file = await inputFile(path, /\\.(?:png|jpe?g|gif|webp|tiff?|bmp)$/i);
    const destination = await outputFile(output, /\\.png$/);
    result = run('convert', [file, '-resize', '1024x1024>', destination]);
  } else if (provider === 'ffmpeg' && action === 'thumbnail') {
    const file = await inputFile(path, /\\.(?:mp4|mov|mkv|webm|avi|mpeg|mpg)$/i);
    const destination = await outputFile(output, /\\.png$/);
    result = run('ffmpeg', [
      '-nostdin', '-v', 'error', '-protocol_whitelist', 'file,pipe',
      '-ss', '00:00:01.000', '-i', file, '-frames:v', '1',
      '-vf', 'scale=1280:-2', '-y', destination,
    ]);
  } else if (provider === 'playwright' && action === 'screenshot') {
    const file = await inputFile(path, /\\.html?$/i);
    const destination = await outputFile(output, /\\.png$/i);
    const browserScript = "const fs=require('node:fs');const{chromium}=require('playwright');(async()=>{const b=await chromium.launch({headless:true,args:['--no-sandbox']});try{const p=await b.newPage({viewport:{width:1280,height:800}});await p.setContent(fs.readFileSync(process.env.CCC_INPUT,'utf8'),{waitUntil:'domcontentloaded',timeout:10000});await p.screenshot({path:process.env.CCC_OUTPUT,fullPage:false,timeout:10000})}finally{await b.close()}})().catch(()=>process.exit(1))";
    result = run('node', ['-e', browserScript], 30000, { CCC_INPUT: file, CCC_OUTPUT: destination });
  } else if (provider === 'security' && action === 'scan') {
    if (!Array.isArray(paths) || !paths.length || paths.length > 20) throw Error('File limit');
    const findings = [];
    for (const path of paths) {
      if (!/\\.(?:js|cjs|mjs|ts|tsx|py|dart)$/.test(path)) throw Error('Unsupported source format');
      const file = await inputFile(path);
      const source = await fs.readFile(file, 'utf8');
      const rules = [
        ['DYNAMIC_EVAL', /\\beval\\s*\\(/g],
        ['DYNAMIC_FUNCTION', /\\bnew\\s+Function\\s*\\(/g],
        ['SHELL_EXECUTION', /\\bexec(?:Sync)?\\s*\\(/g],
        ['UNSAFE_HTML', /\\.innerHTML\\s*=/g],
        ['INSECURE_TLS', /rejectUnauthorized\\s*:\\s*false/g],
        ['EMBEDDED_TOKEN', /\\b(?:gh[pousr]_|github_pat_)[A-Za-z0-9_]{12,}\\b/g],
      ];
      for (const [rule, expression] of rules) {
        let match;
        while ((match = expression.exec(source)) && findings.length < 100) {
          findings.push({
            path, rule, line: source.slice(0, match.index).split('\\n').length,
          });
        }
      }
    }
    result = { scannedFiles: paths.length, findings };
  } else throw Error('Unsupported runtime operation');
} else throw Error('Unknown operation');
if (input.operation === 'runtime' && input.output) {
  const filename = await target(input.output);
  const stat = await fs.lstat(filename);
  if (!stat.isFile() || stat.isSymbolicLink() || stat.nlink !== 1 || stat.size > maxFile) throw Error('Output file limit');
  await list();
}
console.log(JSON.stringify(result));
`;

export type SandboxRequest =
  | { operation: 'bootstrap' }
  | { operation: 'list' }
  | { operation: 'read' | 'delete'; path: string }
  | { operation: 'write'; path: string; contentBase64: string; executable: boolean }
  | { operation: 'test'; paths: string[] }
  | { operation: 'runtime_probe' }
  | {
    operation: 'runtime'; provider: string; action: string;
    path?: string; paths?: string[]; output?: string;
  };

export interface TaskSandbox {
  request(input: SandboxRequest): Promise<unknown>;
}

export class DockerTaskSandbox implements TaskSandbox {
  readonly name: string;
  private closed = false;
  private tail: Promise<unknown> = Promise.resolve();
  private creation: Promise<string> | undefined;
  private readonly signal: AbortSignal;

  constructor(leaseToken: string, signal: AbortSignal) {
    if (!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(leaseToken)) throw new Error('Invalid sandbox identity.');
    this.name = `ccc-sdk-task-${leaseToken}`;
    this.signal = signal;
  }

  async start(files: RepositoryFile[]): Promise<void> {
    this.signal.throwIfAborted();
    this.creation = docker(sandboxCreateArguments(this.name));
    await this.creation;
    this.signal.throwIfAborted();
    await docker(['start', this.name]);
    await this.request({ operation: 'bootstrap' });
    for (const file of files) await this.request({ operation: 'write', ...checkedFile(file) });
  }

  request(input: SandboxRequest): Promise<unknown> {
    const operation = this.tail.then(async () => {
      this.signal.throwIfAborted();
      if (this.closed) throw new Error('Sandbox closed.');
      try {
        const timeout = input.operation === 'runtime_probe' ? 180_000
          : input.operation === 'bootstrap' ? 120_000
          : input.operation === 'runtime' ? 130_000 : 20_000;
        return JSON.parse(await docker([
          'exec', '-i', this.name, 'node', '--input-type=commonjs', '-e',
          `(async () => { ${sandboxProgram} })().catch(() => { console.error('Sandbox operation failed.'); process.exitCode = 1; });`,
        ], Buffer.from(JSON.stringify(input)), timeout)) as unknown;
      } catch {
        this.closed = true;
        throw new Error('Sandbox operation failed or exceeded its safety limit.');
      }
    });
    this.tail = operation.catch(() => undefined);
    return operation;
  }

  async snapshot(): Promise<RepositoryFile[]> {
    const paths = z.array(z.string().transform(checkedPath)).max(maxRepositoryFiles).parse(await this.request({ operation: 'list' }));
    const files: RepositoryFile[] = [];
    for (const path of paths) files.push(checkedFile(await this.request({ operation: 'read', path })));
    if (files.reduce((sum, file) => sum + Buffer.from(file.contentBase64, 'base64').length, 0) > maxRepositoryBytes) {
      throw new Error('Repository output exceeded its safety limit.');
    }
    return files;
  }

  async stop(): Promise<void> {
    this.closed = true;
    // Removing the container also terminates test descendants, unlike killing docker exec.
    if (this.creation) await this.creation.catch(() => undefined);
    await removeTaskSandbox(this.name);
    await this.tail;
  }
}

export async function removeTaskSandbox(name: string): Promise<void> {
  sandboxCreateArguments(name);
  if (!name.startsWith('ccc-sdk-task-')) throw new Error('Not a TaskRun sandbox.');
  const id = await docker(['ps', '-aq', '--filter', `name=^/${name}$`], undefined, 15_000);
  if (!id) return;
  if (!/^[a-f0-9]{12,64}$/.test(id)) throw new Error('Unexpected sandbox identity.');
  await docker(['rm', '-f', id], undefined, 15_000);
}
