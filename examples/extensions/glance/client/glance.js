// A tree view: render returns parts as plain data, and each renderer draws them with its own controls. `tree` in the
// manifest names render for a renderer that draws trees itself (Tower Native); `export` names the Mount the tower
// page mounts, treeMount drawing the same tree with the tower's components.
import { treeMount } from '/lib/view.js'

/** @typedef {import('/lib/view.js').TreePart} TreePart */

/** @type {Record<string, import('/lib/view.js').Tone>} */
const TONES = { needs: 'needs', working: 'working', ready: 'ready', broken: 'broken', quiet: 'neutral' }

/** @type {import('/lib/view.js').Render} */
export const render = (subject, { state }) => {
  const card = /** @type {import('/lib/board.js').Card} */ (subject.value)
  const draft = typeof state.draft === 'string' ? state.draft : ''
  const send = [
    { t: 'call', verb: 'submit', input: { id: card.id, text: draft } },
    { t: 'set', key: 'draft', value: '' },
  ]
  /** @type {TreePart[]} */
  const facts = [
    { t: 'stack', axis: 'h', children: [
      { t: 'text', text: card.callsign, style: 'heading' },
      { t: 'badge', text: card.attention, tone: TONES[card.attention] ?? 'neutral' },
    ] },
    { t: 'text', text: card.worktree?.branch ?? card.checkout, style: 'mono' },
  ]
  if (card.context !== undefined) facts.push({ t: 'progress', value: Math.min(1, card.context / 100), label: `Context ${card.context}%` })
  return {
    t: 'stack', gap: 'l', children: [
      ...facts,
      { t: 'divider' },
      { t: 'stack', axis: 'h', children: [
        { t: 'field', name: 'draft', value: draft, placeholder: `Type to ${card.callsign}`, act: draft.trim() ? send : [] },
        { t: 'button', label: 'Send', primary: true, disabled: !draft.trim(), act: send },
      ] },
      { t: 'toggle', label: 'Show its session id', on: state.showId === true, act: { t: 'set', key: 'showId', value: state.showId !== true } },
      ...(state.showId === true ? [/** @type {TreePart} */ ({ t: 'text', text: card.id, style: 'muted' })] : []),
    ],
  }
}

export const mount = treeMount(render)

/**
 * The strip under a worker's row in the sidebar (`card.widget`, a row): its context, and a button that asks it where it
 * stands. A press on the button acts; a press on the rest of the strip selects the worker, as the row does.
 * @type {import('/lib/view.js').Render}
 */
export const strip = (subject) => {
  const card = /** @type {import('/lib/board.js').Card} */ (subject.value)
  return {
    t: 'stack', axis: 'h', children: [
      card.context === undefined
        ? { t: 'text', text: 'context not measured', style: 'muted' }
        : { t: 'progress', value: Math.min(1, card.context / 100), label: `context ${card.context}%` },
      { t: 'button', label: 'Status?', act: { t: 'call', verb: 'submit', input: { id: card.id, text: 'In two lines: where are you, and what is next?' } } },
    ],
  }
}

export const stripMount = treeMount(strip)
