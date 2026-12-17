import { ansi, palettes, type Ansi } from './design.ts'

let pixel: OffscreenCanvasRenderingContext2D | undefined

/**
 * A colour token as the page computes it at `el`, as `#rrggbb`, or `#rrggbbaa` when translucent, the forms xterm.js
 * and a native renderer parse: a probe takes the token as its colour, which the browser resolves whatever CSS wrote it
 * in (a mix, oklch), and a canvas pixel painted in it gives its sRGB.
 */
export const computedColor = (el: HTMLElement, token: string) => {
  const probe = el.ownerDocument.createElement('i')
  probe.style.cssText = `display: none; color: var(${token})`
  el.append(probe)
  const color = getComputedStyle(probe).color
  probe.remove()
  if (!color) throw new Error(`${token} has no colour at an element outside the document: read it once the element is attached`)
  pixel ??= new OffscreenCanvas(1, 1).getContext('2d', { willReadFrequently: true })!
  pixel.clearRect(0, 0, 1, 1)
  pixel.fillStyle = color
  pixel.fillRect(0, 0, 1, 1)
  const [r, g, b, a] = pixel.getImageData(0, 0, 1, 1).data
  return `#${(a < 255 ? [r, g, b, a] : [r, g, b]).map((c) => c.toString(16).padStart(2, '0')).join('')}`
}

/** A token's CSS variable: `panel2` is `--panel-2`, `brightBlack` among the ANSI ones `--ansi-bright-black`. */
const variable = (name: string) => `--${name.replace(/[A-Z0-9]/g, (c) => `-${c.toLowerCase()}`)}`

/** The palette's colours, each scheme's, without what is not a colour (a mix, the shadows, the backdrop). */
const PALETTE_COLORS = Object.keys(palettes.light).filter((k) => !['pEdgeMix', 'shadow', 'shadowPop', 'backdrop'].includes(k)) as ColorToken[]

type ColorToken = Exclude<keyof typeof palettes.light, 'pEdgeMix' | 'shadow' | 'shadowPop' | 'backdrop'>

/** The colours a page computes at `el` for a renderer that reads no CSS: the palette's, the terminal's text and its sixteen. */
export type ComputedColors = Record<ColorToken | 'termFg', string> & { ansi: Ansi }

/**
 * Every colour token as the page computes it at `el`, whatever theme it loads and scheme and contrast it is in: what a
 * renderer that draws natively paints with, so a theme written as CSS recolours it too. @since 2.91
 */
export const computedColors = (el: HTMLElement): ComputedColors => ({
  ...(Object.fromEntries([...PALETTE_COLORS, 'termFg'].map((k) => [k, computedColor(el, variable(k))])) as Record<ColorToken | 'termFg', string>),
  ansi: Object.fromEntries(Object.keys(ansi).map((k) => [k, computedColor(el, `--ansi${variable(k).slice(1)}`)])) as Ansi,
})
