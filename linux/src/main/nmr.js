// Lokaler, 100 % offline laufender QM-NMR-Server (`standalone_server.py`) für ChemJournal (Linux).
// Entspricht Services/LocalNMRServer.swift.
'use strict';
const fs = require('fs');
const path = require('path');
const net = require('net');
const http = require('http');
const { spawn } = require('child_process');

class LocalNMRServer {
  constructor(app) {
    this.app = app;
    this.proc = null;
    this.runningURL = null;
    this.startingPromise = null;
    this.stderr = '';
  }

  resolveNMRRoot() {
    const candidates = [];
    if (process.env.NMR_SIMULATOR_DIR) candidates.push(process.env.NMR_SIMULATOR_DIR);
    if (process.resourcesPath) candidates.push(path.join(process.resourcesPath, 'NMRSimulator'));
    candidates.push(path.resolve(__dirname, '..', '..', 'NMRSimulator'));
    candidates.push(path.resolve(__dirname, '..', '..', '..', 'macos', 'NMRSimulator'));
    for (const dir of candidates) {
      if (fs.existsSync(path.join(dir, 'backend', 'standalone_server.py'))) return dir;
    }
    return null;
  }

  resolveDataDir(nmrRoot) {
    const candidates = [];
    if (process.env.NMR_DATA_DIR) candidates.push(process.env.NMR_DATA_DIR);
    candidates.push(path.join(nmrRoot, 'data'));
    if (this.app) candidates.push(path.join(this.app.getPath('userData'), 'nmr_data'));
    const xdg = process.env.XDG_DATA_HOME || path.join(require('os').homedir(), '.local', 'share');
    candidates.push(path.join(xdg, 'ChemJournal', 'nmr_data'));
    for (const dir of candidates) {
      try { if (fs.statSync(dir).isDirectory()) return dir; } catch (_) { /* skip */ }
    }
    return null;
  }

  resolvePython(nmrRoot) {
    const xdg = process.env.XDG_DATA_HOME || path.join(require('os').homedir(), '.local', 'share');
    const candidates = [];
    if (process.env.NMR_PYTHON) candidates.push(process.env.NMR_PYTHON);
    candidates.push(path.join(nmrRoot, '.venv', 'bin', 'python3'));
    if (this.app) candidates.push(path.join(this.app.getPath('userData'), 'nmr_venv', 'bin', 'python3'));
    candidates.push(path.join(xdg, 'ChemJournal', 'nmr_venv', 'bin', 'python3'));
    candidates.push('/opt/homebrew/bin/python3', '/usr/local/bin/python3', '/usr/bin/python3');
    for (const bin of candidates) {
      try { fs.accessSync(bin, fs.constants.X_OK); return bin; } catch (_) { /* skip */ }
    }
    return null;
  }

  findFreePort() {
    return new Promise((resolve, reject) => {
      const server = net.createServer();
      server.unref();
      server.on('error', reject);
      server.listen(0, '127.0.0.1', () => {
        const addr = server.address();
        server.close(() => resolve(addr.port));
      });
    });
  }

  checkHealth(baseURL) {
    return new Promise(resolve => {
      const req = http.get(`${baseURL}/api/nmr/health`, { timeout: 1200 }, res => {
        res.resume();
        resolve(res.statusCode >= 200 && res.statusCode < 300);
      });
      req.on('error', () => resolve(false));
      req.on('timeout', () => { req.destroy(); resolve(false); });
    });
  }

  async ensureStarted() {
    if (this.runningURL && this.proc && this.proc.exitCode === null) {
      if (await this.checkHealth(this.runningURL)) return this.runningURL;
    }
    if (this.startingPromise) return this.startingPromise;
    this.startingPromise = this._launchAndWait().finally(() => { this.startingPromise = null; });
    return this.startingPromise;
  }

  async _launchAndWait() {
    this.stopProcess();
    const nmrRoot = this.resolveNMRRoot();
    if (!nmrRoot) {
      throw new Error('Lokales NMR-Simulator-Paket (NMRSimulator) wurde nicht gefunden.');
    }
    const python = this.resolvePython(nmrRoot);
    if (!python) {
      throw new Error('Keine Python-3-Umgebung für den NMR-Simulator gefunden (RDKit/FastAPI erforderlich).');
    }
    const port = await this.findFreePort();
    const baseURL = `http://127.0.0.1:${port}`;
    const env = { ...process.env, PYTHONUNBUFFERED: '1', NMR_PORT: String(port), NMR_HOST: '127.0.0.1' };
    const dataDir = this.resolveDataDir(nmrRoot);
    if (dataDir) env.NMR_DATA_DIR = dataDir;
    const frontendDist = path.join(nmrRoot, 'frontend', 'dist');
    if (fs.existsSync(frontendDist)) env.NMR_FRONTEND_DIST = frontendDist;

    this.stderr = '';
    const script = path.join(nmrRoot, 'backend', 'standalone_server.py');
    const proc = spawn(python, [script, '--host', '127.0.0.1', '--port', String(port)], {
      cwd: path.join(nmrRoot, 'backend'),
      env,
      stdio: ['ignore', 'ignore', 'pipe'],
    });
    this.proc = proc;
    proc.stderr.on('data', chunk => {
      this.stderr = (this.stderr + chunk.toString('utf8')).slice(-4000);
    });
    proc.on('exit', () => {
      if (this.proc === proc) {
        this.proc = null;
        this.runningURL = null;
      }
    });

    const deadline = Date.now() + 30000;
    while (Date.now() < deadline) {
      if (proc.exitCode !== null) {
        throw new Error(`Lokaler NMR-Server beendet (Code ${proc.exitCode}). ${this.stderr.trim() || 'Prüfe, ob RDKit, NumPy und FastAPI installiert sind.'}`);
      }
      if (await this.checkHealth(baseURL)) {
        this.runningURL = baseURL;
        return baseURL;
      }
      await new Promise(r => setTimeout(r, 350));
    }
    this.stopProcess();
    throw new Error('Zeitüberschreitung beim Start des lokalen NMR-Servers.');
  }

  stopProcess() {
    if (this.proc && this.proc.exitCode === null) {
      try { this.proc.kill('SIGTERM'); } catch (_) { /* skip */ }
    }
    this.proc = null;
    this.runningURL = null;
  }

  stop() {
    this.startingPromise = null;
    this.stopProcess();
  }
}

module.exports = { LocalNMRServer };
