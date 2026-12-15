// Saves the Claude plan limits this session knows in ~/.claude/nommeter/ for the menu bar app.
//
// Two sources, both Claude Code's own:
//  - session.measure: the 5-hour and weekly percentages every reply carries (none on some plans);
//  - optionally, Anthropic's usage endpoint every 15 minutes, using the session's own sign-in.
// The file holds numbers and times only, filed under the session that saw them (its transcript file),
// so the app can tell which account and plan each set of numbers belongs to. The app matches the
// session to the sign-in its transcript records. The one thing the mod takes from the sign-in is the
// plan's kind (Pro, Max, Team…), read from Claude Code's config: never a name, email or ID.
import type { EngineInterface, Register, SessionRateLimit } from 'claude-code'

const USAGE_URL = 'https://api.anthropic.com/api/oauth/usage'
const FETCH_EVERY_MS = 15 * 60_000
const RETRY_AFTER_FAIL_MS = 60 * 60_000
const CHECK_EVERY_MS = 60_000
// While a session with plan limits is open, the mod notes it is alive this often (checkedAt), so the
// app can tell a working mod from one a Claude Code update has stopped.
const CONFIRM_EVERY_MS = 60_000

type Window = { percentUsed: number; resetsAt?: string; observedAt: string; source: 'session' | 'usage-api' }
type Plan = 'pro' | 'max' | 'max_5x' | 'max_20x' | 'team' | 'enterprise'
type SessionRecord = {
  transcript: string // empty where the session keeps no transcript on this machine
  plan?: Plan        // the signed-in plan's kind; absent when unknown
  checkedAt: string
  updatedAt?: string
  windows: Record<string, Window>
}
type LimitsFile = {
  version: 1
  updatedAt: string
  checkedAt?: string
  lastFetchAt?: string
  lastFetchOk?: boolean
  // The latest numbers from any session, for app versions that don't read `sessions`.
  windows: Record<string, Window>
  sessions?: Record<string, SessionRecord>
}

// Session records older than the weekly window can't hold a live number.
const KEEP_SESSIONS_MS = 8 * 24 * 60 * 60_000
const MAX_SESSIONS = 100

async function directory($: EngineInterface): Promise<string | undefined> {
  const home = await $.env.get('HOME')
  return home ? `${home}/.claude/nommeter` : undefined
}

async function canPoll($: EngineInterface, dir: string): Promise<boolean> {
  try {
    return (await $.fs.read(`${dir}/settings/collection-mode`)).trim() === 'session-and-poll'
  } catch {
    return false
  }
}

async function load($: EngineInterface, path: string): Promise<LimitsFile> {
  try {
    const v = JSON.parse(await $.fs.read(path)) as LimitsFile
    if (v && typeof v === 'object' && v.windows && typeof v.windows === 'object') return v
  } catch {}
  return { version: 1, updatedAt: new Date(0).toISOString(), windows: {} }
}

// Write a temp file, then rename over the real one, so the app never reads half a file.
async function save($: EngineInterface, path: string, data: LimitsFile): Promise<void> {
  const tmp = `${path}.${Math.random().toString(36).slice(2)}.tmp`
  try {
    await $.fs.write(tmp, JSON.stringify(data, null, 2) + '\n')
    await $.fs.rename(tmp, path)
  } catch (error) {
    try { await $.fs.remove(tmp) } catch {}
    throw error
  }
}

// Temp files a session left when it was stopped between writing and renaming.
const STALE_TMP_MS = 60 * 60_000
async function removeStaleTemps($: EngineInterface): Promise<void> {
  const dir = await directory($)
  if (!dir) return
  const now = await $.clock.now()
  for (const entry of await $.fs.list(dir)) {
    if (entry.kind !== 'file' || !/^claude-(session-)?limits\.json\.[a-z0-9]+\.tmp$/.test(entry.name)) continue
    if (entry.mtimeMs > 0 && now - entry.mtimeMs > STALE_TMP_MS) {
      try { await $.fs.remove(`${dir}/${entry.name}`) } catch {}
    }
  }
}

// The plan's kind from the sign-in Claude Code saved: oauthAccount.organizationType, and for Max the
// rate-limit tier that tells 5x from 20x. Nothing else in the file is kept. Read at most every 10 minutes.
const PLAN_EVERY_MS = 10 * 60_000
let planCache: { at: number; plan?: Plan } | undefined

function planOf(json: unknown): Plan | undefined {
  const account = (json as { oauthAccount?: Record<string, unknown> } | null)?.oauthAccount
  if (!account || typeof account !== 'object') return undefined
  const type = String(account.organizationType ?? '').toLowerCase()
  const tier = `${account.userRateLimitTier ?? ''} ${account.organizationRateLimitTier ?? ''}`.toLowerCase()
  if (type.includes('enterprise')) return 'enterprise'
  if (type.includes('team')) return 'team'
  if (type.includes('max')) return tier.includes('20x') ? 'max_20x' : tier.includes('5x') ? 'max_5x' : 'max'
  if (type.includes('pro')) return 'pro'
  return undefined
}

async function plan($: EngineInterface): Promise<Plan | undefined> {
  const now = await $.clock.now()
  if (planCache && now - planCache.at < PLAN_EVERY_MS) return planCache.plan
  let found: Plan | undefined
  try {
    const dir = (await $.env.get('CLAUDE_CONFIG_DIR')) || (await $.env.get('HOME'))
    if (dir) found = planOf(JSON.parse(await $.fs.read(`${dir}/.claude.json`)))
  } catch {}
  planCache = { at: now, plan: found }
  return found
}

const iso = async ($: EngineInterface) => new Date(await $.clock.now()).toISOString()

// Sessions with no transcript on this machine still need a key; it lasts as long as this process.
const fallbackId = `process-${Math.random().toString(36).slice(2)}`

/** This session's transcript file, read at each use: /clear and resume move a session to another one. */
async function session($: EngineInterface): Promise<{ id: string; transcript: string }> {
  let transcript = ''
  try { transcript = (await $.session.info()).transcriptPath ?? '' } catch {}
  const id = transcript.split('/').pop()?.replace(/\.jsonl$/, '')
  return { id: id || fallbackId, transcript }
}

/** Adds or updates this session's record, and drops records too old to matter or that hold no numbers. */
function file(data: LimitsFile, id: string, record: SessionRecord, now: number): void {
  const sessions = { ...(data.sessions ?? {}), [id]: record }
  const newest = (r: SessionRecord) =>
    Math.max(Date.parse(r.checkedAt) || 0, ...Object.values(r.windows ?? {}).map(w => Date.parse(w.observedAt) || 0))
  const kept = Object.entries(sessions)
    .filter(([key, r]) => r && typeof r === 'object' && now - newest(r) < KEEP_SESSIONS_MS
      && (key === id || Object.keys(r.windows ?? {}).length > 0))
    .sort(([, a], [, b]) => newest(b) - newest(a))
    .slice(0, MAX_SESSIONS)
  data.sessions = Object.fromEntries(kept)
}

/** five_hour, seven_day, seven_day_opus, …: every top-level window with a numeric utilization. */
function parseUsage(json: unknown, observedAt: string): Record<string, Window> {
  const out: Record<string, Window> = {}
  if (!json || typeof json !== 'object') return out
  for (const [key, v] of Object.entries(json as Record<string, unknown>)) {
    if (key === 'extra_usage' || !v || typeof v !== 'object') continue
    const w = v as { utilization?: unknown; resets_at?: unknown }
    if (typeof w.utilization !== 'number') continue
    out[key] = {
      percentUsed: w.utilization,
      resetsAt: typeof w.resets_at === 'string' ? w.resets_at : undefined,
      observedAt,
      source: 'usage-api',
    }
  }
  // Model-specific weekly limits can also arrive as limits[] entries of kind weekly_scoped.
  const limits = (json as { limits?: unknown }).limits
  if (Array.isArray(limits)) {
    for (const l of limits as Array<Record<string, unknown>>) {
      if (l?.kind !== 'weekly_scoped' || typeof l.percent !== 'number' || l.scope == null) continue
      const scope = typeof l.scope === 'string' ? l.scope : String((l.scope as { name?: unknown }).name ?? '')
      if (!scope) continue
      out[`seven_day:${scope}`] = {
        percentUsed: l.percent,
        resetsAt: typeof l.resets_at === 'string' ? l.resets_at : undefined,
        observedAt,
        source: 'usage-api',
      }
    }
  }
  return out
}

async function fetchIfDue($: EngineInterface): Promise<void> {
  const dir = await directory($)
  if (!dir || !(await canPoll($, dir))) return
  const path = `${dir}/claude-limits.json`
  const data = await load($, path)
  const now = await $.clock.now()
  const last = data.lastFetchAt ? Date.parse(data.lastFetchAt) : 0
  const wait = data.lastFetchOk === false ? RETRY_AFTER_FAIL_MS : FETCH_EVERY_MS
  if (now - last < wait) return

  const at = await iso($)
  let windows: Record<string, Window> = {}
  try {
    const auth = await $.session.authorize()
    if (auth?.kind === 'bearer' && await canPoll($, dir)) {
      const r = await $.http.fetch(USAGE_URL, { auth: auth.handle, headers: { 'anthropic-beta': 'oauth-2025-04-20' } })
      if (r.ok) windows = parseUsage(JSON.parse(r.text), at)
    }
  } catch {}

  if (!(await canPoll($, dir))) return
  const fresh = await load($, path) // another session may have written meanwhile
  if (fresh.lastFetchAt && Date.parse(fresh.lastFetchAt) >= Date.parse(at)) return
  const ok = Object.keys(windows).length > 0
  const next: LimitsFile = {
    ...fresh,
    updatedAt: ok ? at : fresh.updatedAt,
    lastFetchAt: at,
    lastFetchOk: ok,
    // The endpoint's list is the account's current set of windows; it replaces the old one.
    windows: ok ? windows : fresh.windows,
  }
  if (ok) {
    const { id, transcript } = await session($)
    file(next, id, { transcript, plan: await plan($), checkedAt: at, updatedAt: at, windows }, Date.parse(at))
  }
  await save($, path, next)
}

async function recordSession($: EngineInterface, limits: readonly SessionRateLimit[], numbers: boolean,
                             seenAt: string): Promise<void> {
  const dir = await directory($)
  if (!dir) return
  const path = `${dir}/claude-session-limits.json`
  const at = await iso($)
  const { id, transcript } = await session($)
  const data = await load($, path)
  if (!data.checkedAt || Date.parse(data.checkedAt) < Date.parse(at)) data.checkedAt = at
  const mine: SessionRecord = data.sessions?.[id] ?? { transcript, checkedAt: at, windows: {} }
  mine.transcript = transcript
  const kind = await plan($)
  if (kind) mine.plan = kind; else delete mine.plan
  if (!mine.windows || typeof mine.windows !== 'object') mine.windows = {}
  mine.checkedAt = at
  // A heartbeat only says the mod is alive: another session may hold newer numbers. It does file this
  // session's numbers when its record lacks them or holds others (the timer saw them first, or another
  // session's write replaced the file in between), so the app can always tell whose numbers they are.
  // Repaired numbers keep the time this session saw them, so they never look newer than they are
  // (after /clear too, when the new transcript has no record yet).
  for (const l of limits) {
    if (l.kind !== 'five_hour' && l.kind !== 'seven_day') continue
    const stored = mine.windows[l.kind]
    if (!numbers && stored) {
      const same = stored.percentUsed === l.percentUsed && (stored.resetsAt ?? '') === (l.resetsAt ?? '')
      // Never over a number at least as new: another process may share this transcript.
      if (same || !seenAt || Date.parse(stored.observedAt) >= Date.parse(seenAt)) continue
    }
    // seenAt is empty only on the timer's first look, before this session saw its numbers change.
    const observedAt = numbers ? at : (seenAt || at)
    const window: Window = { percentUsed: l.percentUsed, resetsAt: l.resetsAt, observedAt, source: 'session' }
    mine.windows[l.kind] = window
    if (!mine.updatedAt || Date.parse(mine.updatedAt) < Date.parse(observedAt)) mine.updatedAt = observedAt
    if (!numbers) continue
    const previous = data.windows[l.kind]
    if (previous && Date.parse(previous.observedAt) > Date.parse(at)) continue
    data.windows[l.kind] = window
  }
  if (numbers && Date.parse(data.updatedAt) < Date.parse(at)) data.updatedAt = at
  file(data, id, mine, Date.parse(at))
  await save($, path, data)
}

// This session's last recorded numbers and when it last wrote anything.
let lastSignature = ''
let lastWrite = 0
let lastSeenAt = '' // when this session's numbers last changed (empty: not seen change yet)
let recording = Promise.resolve()

/**
 * Records changed numbers right away; otherwise notes once a minute that the mod is alive.
 * The timer's first look in a session only seeds what it compares against: before this session's
 * first reply, its figures may be older than numbers another session has saved.
 */
async function observe($: EngineInterface, rateLimits: readonly SessionRateLimit[], fromTimer: boolean): Promise<void> {
  const limits = rateLimits.filter(l => l.kind === 'five_hour' || l.kind === 'seven_day')
  if (limits.length === 0) return // off a subscription: nothing to report, and no heartbeat either
  const signature = limits.map(l => `${l.kind}:${l.percentUsed}:${l.resetsAt ?? ''}`).join('|')
  const now = await $.clock.now()
  const changed = signature !== lastSignature && !(fromTimer && lastSignature === '')
  if (!changed && now - lastWrite < CONFIRM_EVERY_MS) return
  const previous = { lastSignature, lastWrite, lastSeenAt }
  lastSignature = signature
  lastWrite = now
  if (changed) lastSeenAt = new Date(now).toISOString()
  const seenAt = lastSeenAt
  recording = recording.then(() => recordSession($, limits, changed, seenAt)).catch(() => {
    if (lastSignature === signature) ({ lastSignature, lastWrite, lastSeenAt } = previous)
  })
}

// The measure event fires only at turn ends and whole-point moves, so a timer also checks in.
async function tick($: EngineInterface): Promise<void> {
  try { await observe($, (await $.session.usage()).rateLimits, true) } catch {}
  await poll($)
}

// Top level: the engine only lets $ be handed to functions declared at the top of the file.
let polling = false
async function poll($: EngineInterface): Promise<void> {
  if (polling) return
  polling = true
  try { await fetchIfDue($) } catch {} finally { polling = false }
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const result = await next(e)
    void removeStaleTemps($).catch(() => {})
    void tick($)
    $.clock.every(CHECK_EVERY_MS, () => void tick($))
    return result
  })

  on('session.measure', async ($, e, next) => {
    try { await observe($, e.rateLimits, false) } catch {}
    return next(e)
  })
}
