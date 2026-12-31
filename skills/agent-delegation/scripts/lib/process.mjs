import {execFileSync, spawn} from 'node:child_process'
import {writeFileSync} from 'node:fs'
import {join, normalize} from 'node:path'

const windows = process.platform === 'win32'
const system32 = () => join(process.env.SystemRoot || 'C:\\Windows', 'System32')
const active = new Set()
let interruption = null

// A batch file parses its arguments twice: once by cmd.exe, once as %*.
const meta = /([()\][%!^"`<>&|;, *?])/g
function batchArgument(value) {
  const quoted = '"' + String(value).replace(/(\\*)"/g, '$1$1\\"').replace(/(\\*)$/, '$1$1') + '"'
  return quoted.replace(meta, '^$1').replace(meta, '^$1')
}

export function launchSpec(cli, args) {
  if (!cli.batch) return {command: cli.command, args: [...cli.prefix, ...args], options: {}}
  const line = [normalize(cli.command).replace(meta, '^$1'), ...args.map(batchArgument)].join(' ')
  return {command: join(system32(), 'cmd.exe'), args: ['/d', '/s', '/c', `"${line}"`], options: {windowsVerbatimArguments: true}}
}

export function stopProcess(child) {
  if (!child.pid || child.exitCode !== null || child.signalCode !== null) return
  try {
    // A wrapper's own exit would leave the client it started running.
    if (windows) execFileSync(join(system32(), 'taskkill.exe'), ['/PID', String(child.pid), '/T', '/F'], {stdio: 'ignore', windowsHide: true})
    else child.kill('SIGTERM')
  } catch { child.kill() }
}

export function interrupt(signal) {
  interruption = Error('Interrupted by ' + signal)
  for (const child of active) stopProcess(child)
}

export function startProcess(cli, args, {cwd, env}) {
  if (interruption) throw interruption
  const spec = launchSpec(cli, args)
  const child = spawn(spec.command, spec.args, {cwd, env, windowsHide: true, stdio: 'pipe', ...spec.options})
  active.add(child)
  child.stdout.setEncoding('utf8')
  child.stderr.setEncoding('utf8')
  // A client can answer or fail before it has read all of its input.
  child.stdin.on('error', error => { if (!['EPIPE', 'EOF', 'ECONNRESET'].includes(error.code)) child.emit('error', error) })
  // A detached helper can inherit the pipe handles on Windows and keep them open.
  // Bound only the drain after the client has exited, never its running time.
  let drain
  child.once('exit', () => {
    active.delete(child)
    drain = setTimeout(() => { child.stdout.destroy(); child.stderr.destroy() }, 1000)
  })
  child.once('error', () => active.delete(child))
  child.once('close', () => clearTimeout(drain))
  return child
}

function lineReader(onLine) {
  let rest = ''
  return {
    push(chunk) {
      const parts = (rest + chunk).split('\n')
      rest = parts.pop()
      for (const line of parts) onLine(line.replace(/\r$/, ''))
    },
    end() { if (rest) onLine(rest) },
  }
}

function toError(value) {
  try {
    const isErr = value instanceof Error
    const err = new Error(isErr ? String(value.message) : String(value))
    if (isErr && typeof value.code === 'string') err.code = value.code
    return err
  } catch { return new Error('Stream callback failed') }
}

// Resolves for every exit code. The caller reads the outcome from the output.
export function runProcess(cli, args, {cwd, env, input = '', onLine = () => {}, timeout} = {}) {
  return new Promise((resolve, reject) => {
    const child = startProcess(cli, args, {cwd, env})
    let stdout = '', stderr = '', expired = false, hasCallbackError = false, callbackError = null
    const failCallback = error => {
      if (hasCallbackError) return
      hasCallbackError = true
      try { callbackError = toError(error) } finally { stopProcess(child) }
    }
    const safeOnLine = (line, stream) => {
      if (hasCallbackError) return
      try { onLine(line, stream) } catch (error) { failCallback(error) }
    }
    const out = lineReader(line => safeOnLine(line, 'stdout'))
    const err = lineReader(line => safeOnLine(line, 'stderr'))
    const timer = timeout && setTimeout(() => { expired = true; stopProcess(child) }, timeout)
    child.on('error', error => { clearTimeout(timer); reject(hasCallbackError ? callbackError : error) })
    child.stdout.on('data', chunk => { stdout += chunk; out.push(chunk) })
    child.stderr.on('data', chunk => { stderr += chunk; err.push(chunk) })
    child.once('close', code => {
      clearTimeout(timer)
      out.end()
      err.end()
      if (hasCallbackError) reject(callbackError)
      else if (interruption) reject(interruption)
      else if (expired) reject(Error('Client timed out'))
      else resolve({code, stdout, stderr})
    })
    child.stdin.end(input, 'utf8')
  })
}

// Never replace an earlier answer.
export function writeOutputFile(file, text) {
  try {
    writeFileSync(file, text, {encoding: 'utf8', flag: 'wx'})
  } catch (error) {
    throw error.code === 'EEXIST' ? Error('Output file already exists: ' + file) : error
  }
}
