/** Build a separate, local Mac preview. Run with node --import tsx scripts/build-native.ts from the checkout. */
import { execFileSync } from 'node:child_process'
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, renameSync, rmSync, statSync } from 'node:fs'
import path from 'node:path'
import { build, type Plugin } from 'esbuild'
import { renderIcon } from '../src/app.ts'
import { withoutParentSession } from '../src/shared/env.ts'

const here = path.join(import.meta.dirname, '..', 'apps', 'native')
const out = path.join(here, 'out')
const app = path.join(out, 'Tower Native.app')
const run = (program: string, ...args: string[]) =>
  execFileSync(program, args, { cwd: here, stdio: 'inherit', env: withoutParentSession(process.env) })

run('swift', 'build', '-c', 'release', '--scratch-path', 'out/build', '--only-use-versions-from-resolved-file')
// Assemble and verify a fresh bundle before replacing a working copy. SwiftPM checkouts are read-only.
const staging = mkdtempSync(path.join(out, 'assemble-'))
const next = path.join(staging, path.basename(app))
const contents = path.join(next, 'Contents')
const resources = path.join(contents, 'Resources')
const icon = path.join(resources, 'AppIcon.icns')
const currentIcon = path.join(app, 'Contents/Resources/AppIcon.icns')
mkdirSync(path.join(contents, 'MacOS'), { recursive: true })
mkdirSync(resources, { recursive: true })
copyFileSync(path.join(out, 'build/release/TowerNative'), path.join(contents, 'MacOS/TowerNative'))
copyFileSync(path.join(out, 'build/checkouts/SwiftTerm/LICENSE'), path.join(resources, 'SwiftTerm-LICENSE'))
copyFileSync(path.join(here, 'Info.plist'), path.join(contents, 'Info.plist'))
copyFileSync(path.join(here, 'panel.html'), path.join(resources, 'panel.html'))
copyFileSync(path.join(here, 'command.html'), path.join(resources, 'command.html'))
// The library files are named re-exports. Only initialize the modules this DOM-free client uses.
const plugins: Plugin[] = [{
  name: 'tower-library',
  setup(builder) {
    const library = path.join(import.meta.dirname, '..', 'src', 'lib')
    builder.onResolve({ filter: /^\.\.\/.+\.ts$/ }, (args) => {
      if (args.resolveDir === library) return { path: path.resolve(library, args.path), sideEffects: false }
    })
  },
}]
// Keep language grammars out of the board and terminal contexts. Only the
// background highlighter needs them, once per app, when a source view opens.
await build({
  entryPoints: [path.join(here, 'source.ts')],
  outfile: path.join(resources, 'source.js'),
  bundle: true,
  platform: 'browser',
  target: 'safari17',
  format: 'iife',
  globalName: 'Source',
  plugins,
})
for (const name of ['highlight.js', 'diff']) {
  copyFileSync(path.resolve(here, '../../node_modules', name, 'LICENSE'), path.join(resources, name + '-LICENSE'))
}
await build({
  entryPoints: [path.join(here, 'core.ts')],
  outfile: path.join(resources, 'core.js'),
  bundle: true,
  platform: 'neutral',
  target: 'safari17',
  format: 'iife',
  globalName: 'Native',
  plugins,
})
if (existsSync(currentIcon) && statSync(currentIcon).mtimeMs >= statSync(path.join(here, '../macos/icon.svg')).mtimeMs) copyFileSync(currentIcon, icon)
else await renderIcon(icon)
run('codesign', '--force', '--sign', '-', next)
run('codesign', '--verify', '--strict', next)
const previous = path.join(staging, 'previous.app')
if (existsSync(app)) renameSync(app, previous)
try {
  renameSync(next, app)
} catch (error) {
  if (existsSync(previous)) renameSync(previous, app)
  throw error
}
rmSync(staging, { recursive: true })
console.log(app)
