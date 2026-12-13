import type { Register } from 'claude-code'

/**
 * /rtl -- apply the RTL snippet to every Claude Desktop view.
 *
 * Why a slash command at all: the previous trigger was a global Ctrl+Alt+R
 * hotkey, which fires wherever the keyboard happens to be pointing. Running
 * it from inside Claude removes that whole class of surprise, and the mod is
 * a supported extension point rather than a .lnk with a hotkey attached.
 *
 * The injection itself is scripts/cdp-inject.ps1: it talks to Electron's
 * main-process inspector over a local socket and evaluates the snippet in
 * every webContents. It synthesizes no clicks and no keystrokes, so it
 * cannot steal focus or type into another application.
 */

const INJECTOR = 'scripts/cdp-inject.ps1'
const LAUNCHER = 'claude-rtl.ps1'
const SNIPPET = 'scripts/inject-snippet.js'
const TIMEOUT_MS = 120_000

/** The inspector is opened by the user once per Claude run; say so plainly. */
const ENABLE_HINT =
  'Open it once for this Claude run:\n' +
  '  hamburger menu -> Developer -> Enable Main Process Debugger\n' +
  'The fix applies by itself the moment you do -- nothing to re-run.'

interface PwshRun {
  exitCode: number
  stdout: string
  stderr: string
}

/** Only the slice of the mod context these helpers need. */
interface PwshHost {
  plugin: { root: string }
  process: { run(argv: string[], opts: { timeoutMs: number }): Promise<PwshRun> }
}

/** Run one of this plugin's PowerShell entry points. */
async function runPwsh($: PwshHost, file: string, args: string[] = []): Promise<PwshRun> {
  return $.process.run(
    ['powershell', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', `${$.plugin.root}/${file}`, ...args],
    { timeoutMs: TIMEOUT_MS },
  )
}

/** Inject into every live view. Shared by /rtl and session.start. */
async function runInjector($: PwshHost): Promise<PwshRun> {
  return runPwsh($, INJECTOR, ['-SnippetPath', `${$.plugin.root}/${SNIPPET}`])
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await $.command.register({
      name: 'rtl',
      description: 'Apply Hebrew/RTL rendering to every Claude Desktop view',
    })

    const started = await next(e)

    // Inject without being asked. The inspector is opened once per Claude run,
    // but views keep arriving after that -- a session in its own window most of
    // all, which is created long after any earlier /rtl and so came up LTR.
    // Running the injector on every session start closes that gap: a new window
    // covers itself as it opens, and the run also re-installs the
    // 'web-contents-created' hook in case this is the first one of the app run.
    // Not awaited. The injector is a PowerShell spawn, and when the inspector
    // is closed -- the common case, since it is opened by hand once per Claude
    // run -- it still has to knock on both candidate ports first. Measured on
    // Windows, a closed loopback port is not refused instantly: ~2.2s through
    // Invoke-RestMethod and ~0.35s through a raw TCP connect, so even after
    // switching the probe to TCP this is a second of work that no one is
    // waiting for. Nothing here blocks on it, so let the session start.
    void runInjector($)
      .then(async ({ stdout, stderr }) => {
        if (!/No inspector on|inspector is not open/i.test(`${stdout}\n${stderr}`)) return

        // The Developer-menu click cannot be automated -- every route is shut
        // on purpose (see README) -- so the remaining cost is not the click
        // itself but having to REMEMBER it: Hebrew simply came up broken, with
        // nothing to say why. Start the watcher, so the click lands whenever it
        // happens, and point at it once.
        //
        // Once, because Start-InspectorWatcher refuses a second watcher while
        // one is alive: its single-instance guard is also the toast's guard, so
        // opening ten sessions before clicking still says this one time.
        const { stdout: watch } = await runPwsh($, LAUNCHER, ['-Mode', 'Watch'])
        if (/Watching for the inspector/.test(watch)) {
          $.ui.toast(
            'Hebrew/RTL needs one click for this Claude run: hamburger menu -> ' +
              'Developer -> Enable Main Process Debugger. It applies by itself the moment you do.',
          )
        }
      })
      .catch(() => {
        // Never let injection failure surface as an unhandled rejection.
      })

    // What used to live here: a version watcher that copied a changed snippet
    // to the clipboard so the user could paste it over a snippet SAVED by hand
    // in DevTools. That workflow is gone -- the injector and the
    // 'web-contents-created' hook both read the file directly, so a saved copy
    // is dead weight that can only go stale. Taking over the clipboard to
    // maintain it was the last piece of this mod that asked anything of the
    // user. (-Mode CopySnippet still copies it on request.)

    return started
  })

  on('command.run', { command: 'rtl' }, async $ => {
    const { exitCode, stdout, stderr } = await runInjector($)

    const out = `${stdout}\n${stderr}`

    // The injector prints one "... applied (N elements tagged ...)" line per
    // view it reached. Surfacing the count is what tells the user it actually
    // landed on the chat and not only on the window chrome.
    const applied = out
      .split('\n')
      .map(line => line.match(/applied \((\d+) elements tagged/))
      .filter((m): m is RegExpMatchArray => m !== null)

    if (applied.length > 0) {
      const tagged = applied.reduce((sum, m) => sum + Number(m[1]), 0)
      return {
        text:
          `RTL applied to ${applied.length} view(s); ${tagged} elements tagged.\n` +
          'Views opened later cover themselves -- the run installs a hook, and ' +
          'every new session re-runs this anyway.',
      }
    }

    // cdp-inject.ps1 says "No inspector on 127.0.0.1 (...)"; the launcher says
    // "Main-process inspector is not open". Match what either one prints.
    if (/No inspector on|inspector is not open/i.test(out)) {
      return { text: `The main-process inspector is closed, so nothing could be injected.\n${ENABLE_HINT}` }
    }

    return {
      text:
        `The injector did not report any view (exit ${exitCode}).\n` +
        `${ENABLE_HINT}\n\n` +
        out.trim().slice(-1500),
    }
  })
}
