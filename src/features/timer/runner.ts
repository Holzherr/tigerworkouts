/**
 * The timer engine: expands a runsheet into slots (work, rest) and steps through them. Pure: every
 * transition takes `now` in ms so it can be tested without a clock. The React hook adds the
 * interval, sounds, wake lock and persistence.
 */
import { amountsOf, countsReps, extraLogs, hasLoad, measureOf, plannedSet, rungSteps, scoreType, type Block, type ExerciseRef, type ExerciseStep, type ItemRole, type Runsheet, type SetPlan, type SetType, type Step } from '@/features/runsheet/model';
import type { RoundSplit, SessionResult, SetResult, StepResult } from '@/features/runsheet/progression';

export interface Slot {
  id: string;
  kind: 'work' | 'rest';
  step: Step;
  /** Countdown length. Undefined = user-paced (reps, max, distance), ends on Done. */
  seconds?: number;
  blockId?: string;
  blockName?: string;
  mode: 'loose' | 'rounds' | 'fortime' | 'amrap' | 'emom' | 'ladder';
  round: number;
  rounds: number;
  /** emom: the rest fills the minute; seconds is computed from the block start on entry. */
  untilBoundary?: boolean;
  everySec?: number;
  /** ladder rung value for the label. */
  rung?: number;
  /** amrap/fortime: the cap on the whole block, seconds. */
  capSec?: number;
  /** rounds blocks: what the step prescribes for this set on its own (step.sets[round]). Its reps
   * are already in step.forValue; its load is read by effectiveTarget. */
  plan?: SetPlan;
  /** Which top-level item (block or loose step) this slot belongs to, 0-based, and how many there are. */
  part: number;
  parts: number;
  /** The item's role: a warm-up or cool-down is not part of a for-time score. */
  role?: ItemRole;
}

export type Phase = 'ready' | 'lead' | 'running' | 'paused' | 'done';

export interface Actual {
  target?: number;
  incline?: number;
  reps?: number;
  changes: { atSec: number; target: number }[];
  /** The set's type changed on the grid; over the plan's. */
  type?: SetType;
  doneAt?: number;
  /** Session time when it was done, seconds, pauses excluded. */
  at?: number;
  /** Seconds worked on the set, kept when it is done: see `workedSeconds`. */
  seconds?: number;
  /** Distance or calories done, changed from the plan on the timer card or the set grid. */
  meters?: number;
  calories?: number;
}

export interface RunState {
  runsheetId: string;
  title: string;
  slots: Slot[];
  i: number;
  phase: Phase;
  startedAt: number;
  endedAt?: number;
  /** When the current slot (or lead-in) started, ms. */
  slotStartedAt: number;
  /** Countdown end, ms; undefined for user-paced. */
  endsAt?: number;
  /** Remaining ms captured on pause. */
  remainingMs?: number;
  pausedMs: number;
  pausedAt?: number;
  actuals: Record<string, Actual>;
  dropped: string[];
  /** ms at which each block's first slot started, for caps and EMOM boundaries. A pause taken
   * inside a block moves its start later by the pause, so the block's clock excludes it. */
  blockStart: Record<string, number>;
  /** Slots completed per block (for AMRAP scoring). */
  blockDone: Record<string, number>;
  leadSec: number;
  /** What a pause interrupted, so resuming goes back to it: the lead-in or a running slot. */
  pausedFrom?: 'lead' | 'running';
  /** Session time, seconds, pauses excluded, at which each part (block or loose step) started and
   * was left. A for-time score is the time spent in the main parts: no lead-in, no gate, no warm-up. */
  partAt?: Record<number, number>;
  partOut?: Record<number, number>;
  /** Blocks whose time cap ran out before they were finished, and blocks ended early from the
   * menu: a for-time block in either did not finish, so its time is not a finish time. */
  capped?: string[];
  endedEarly?: string[];
  /** Session time, seconds, each round of a block began its work, by block id and round: a round's
   * time runs from here, so the rest before it is not counted in it. */
  roundAt?: Record<string, Record<number, number>>;
  /** A countdown passed without running, started from its row (see `completeSet`): the slot it runs
   * in (`at`) and the slot the timer was on, which it goes back to when the countdown is over. */
  detour?: { at: string; to: string };
  /** Reps into the round an AMRAP's cap cut short, by block id: asked once, at the cap, when its
   * rounds were ticked whole (see `roundSlots`), and added to the score. */
  extraReps?: Record<string, number>;
}

const LEAD_SEC = 5;

const slotSeconds = (s: Step): number | undefined => {
  if (s.kind === 'rest') return s.seconds;
  if (s.forMode === 'seconds') return s.forValue;
  if (s.forMode === 'minutes') return s.forValue * 60;
  if (s.forMode === 'segment') return s.endSeconds !== undefined && s.startSeconds !== undefined ? s.endSeconds - s.startSeconds : undefined;
  return undefined;
};

const estimate = (s: Step) => slotSeconds(s) ?? (s.kind === 'exercise' ? (s.forValue || 10) * 3 : 30);

/** Expand a runsheet into the ordered slot list the timer walks. Dropped step ids are skipped. */
export const expand = (r: Runsheet, dropped: string[] = []): Slot[] => {
  const out: Slot[] = [];
  const skip = new Set(dropped);
  let n = 0;
  const parts = r.items.filter(i => i.kind !== 'ref').length;
  let part = -1;
  let role: ItemRole | undefined;
  const push = (step: Step, extra: Partial<Slot> & Pick<Slot, 'mode' | 'round' | 'rounds'>) => {
    if (skip.has(step.id)) return;
    out.push({ id: `${step.id}#${n++}`, kind: step.kind === 'rest' ? 'rest' : 'work', step, seconds: slotSeconds(step), part, parts, ...(role ? { role } : {}), ...extra });
  };
  for (const it of r.items) {
    if (it.kind === 'ref') continue;
    part++;
    role = it.role;
    if (it.kind !== 'block') {
      push(it, { mode: 'loose', round: 0, rounds: 1 });
      continue;
    }
    const b = it as Block;
    const mode = b.mode ?? 'rounds';
    const base = { blockId: b.id, blockName: b.name, mode } as const;
    const between = (round: number, rounds: number) => {
      if (b.restBetweenSec && round < rounds - 1) out.push({ id: `${b.id}:between#${n++}`, kind: 'rest', step: { kind: 'rest', id: `${b.id}:between`, seconds: b.restBetweenSec }, seconds: b.restBetweenSec, part, parts, ...(role ? { role } : {}), ...base, round, rounds });
    };
    if (mode === 'ladder') {
      const rungs = b.ladder ?? [b.repeat];
      rungs.forEach((rung, ri) => {
        const steps = rungSteps(b, rung);
        const lastWork = steps.reduce((k, s, j) => (s.kind === 'exercise' ? j : k), -1);
        steps.forEach((s, j) => {
          if (j > lastWork && lastWork >= 0 && (ri === rungs.length - 1 || !!b.restBetweenSec)) return;
          push(s, { ...base, round: ri, rounds: rungs.length, rung, capSec: b.timeCapSec || undefined });
        });
        between(ri, rungs.length);
      });
      continue;
    }
    if (mode === 'emom') {
      const every = b.everySec ?? 60;
      for (let m = 0; m < b.repeat; m++) {
        for (const s of b.steps) if (s.kind === 'exercise') push(s, { ...base, round: m, rounds: b.repeat, everySec: every });
        out.push({ id: `${b.id}:wait#${n++}`, kind: 'rest', step: { kind: 'rest', id: `${b.id}:wait`, seconds: every }, seconds: every, untilBoundary: true, everySec: every, part, parts, ...(role ? { role } : {}), ...base, round: m, rounds: b.repeat });
      }
      continue;
    }
    const roundLen = b.steps.reduce((t, s) => t + estimate(s), 0);
    // An amrap's rounds are a guess to start from: a capped one grows a round at a time (see
    // extendAmrap) and ends on the cap, however fast the rounds go.
    const rounds = mode === 'amrap' ? Math.max(2, Math.ceil((b.timeCapSec || 600) / Math.max(15, roundLen))) : Math.max(1, b.repeat);
    const cap = (mode === 'amrap' || mode === 'fortime') && b.timeCapSec ? b.timeCapSec : undefined;
    // A rest after the round's last exercise is a rest before the next round: the last round has
    // none (the gate or the end follows), and a rest between rounds stands in for it rather than
    // running after it. An amrap keeps it, since its rounds run on until the cap.
    const lastWork = b.steps.reduce((k, s, j) => (s.kind === 'exercise' ? j : k), -1);
    const trailing = (j: number, ri: number) => mode !== 'amrap' && j > lastWork && lastWork >= 0 && (ri === rounds - 1 || !!b.restBetweenSec);
    const amrapTrailing = (j: number) => mode === 'amrap' && j > lastWork && lastWork >= 0 && !!b.restBetweenSec;
    for (let ri = 0; ri < rounds; ri++) {
      for (const [j, s] of b.steps.entries()) {
        if (trailing(j, ri) || amrapTrailing(j)) continue;
        const extra = { ...base, round: ri, rounds, capSec: cap };
        if (mode !== 'rounds' || s.kind !== 'exercise' || !s.sets?.length) {
          push(s, extra);
          continue;
        }
        // A set with its own reps runs them; its load goes on the slot for effectiveTarget.
        const own = s.sets[ri];
        const plan = own && (own.reps !== undefined || own.load !== undefined || own.type !== undefined) ? own : undefined;
        push({ ...s, forValue: plannedSet(s, ri).reps }, { ...extra, ...(plan ? { plan } : {}) });
      }
      between(ri, rounds);
    }
  }
  return out;
};

export const start = (r: Runsheet, now: number, dropped: string[] = []): RunState => ({
  runsheetId: r.id ?? r.title,
  title: r.title,
  slots: expand(r, dropped),
  i: 0,
  phase: 'lead',
  startedAt: now,
  slotStartedAt: now,
  endsAt: now + LEAD_SEC * 1000,
  pausedMs: 0,
  actuals: {},
  dropped,
  blockStart: {},
  blockDone: {},
  leadSec: LEAD_SEC,
});

export const current = (s: RunState): Slot | undefined => s.slots[s.i];
export const next = (s: RunState): Slot | undefined => s.slots[s.i + 1];

/** Seconds since the session started, excluding pauses. */
export const elapsed = (s: RunState, now: number) => Math.max(0, ((s.endedAt ?? (s.phase === 'paused' && s.pausedAt ? s.pausedAt : now)) - s.startedAt - s.pausedMs) / 1000);
/** Seconds left in the current countdown, or seconds elapsed in a user-paced slot (negative sign convention: returns {left} or {spent}). */
export const clock = (s: RunState, now: number): { left?: number; spent: number } => {
  if (s.phase === 'ready') return { left: current(s)?.seconds, spent: 0 };
  if (s.phase === 'paused') return { left: s.remainingMs !== undefined ? s.remainingMs / 1000 : undefined, spent: ((s.pausedAt ?? now) - s.slotStartedAt) / 1000 };
  const spent = (now - s.slotStartedAt) / 1000;
  return { left: s.endsAt !== undefined ? Math.max(0, (s.endsAt - now) / 1000) : undefined, spent };
};
/** Seconds the current block has been running (for caps, fortime and amrap clocks). */
export const blockElapsed = (s: RunState, now: number) => {
  const c = current(s);
  if (!c?.blockId || s.blockStart[c.blockId] === undefined) return 0;
  const end = s.phase === 'paused' && s.pausedAt ? s.pausedAt : now;
  return Math.max(0, (end - s.blockStart[c.blockId]) / 1000);
};

/** Seconds left on the current block's cap (amrap, capped fortime); undefined for an uncapped block. */
export const capLeft = (s: RunState, now: number): number | undefined => {
  const c = current(s);
  if (!c?.capSec || s.phase === 'ready' || s.phase === 'lead') return undefined;
  return Math.max(0, c.capSec - blockElapsed(s, now));
};

/** EMOM work: seconds left in the minute (or whatever the interval is) the set belongs to. */
export const minuteLeft = (s: RunState, now: number): number | undefined => {
  const c = current(s);
  if (c?.mode !== 'emom' || c.kind !== 'work' || !c.everySec || (s.phase !== 'running' && s.phase !== 'paused')) return undefined;
  return Math.max(0, (c.round + 1) * c.everySec - blockElapsed(s, now));
};

/** Move to slot i. Entering a new block going forward parks the timer in `ready` until the user
 * taps Start block, so equipment changes don't eat the countdown. A loose step runs straight on:
 * a gate before each one was a tap for nothing. */
const enter = (st: RunState, i: number, now: number): RunState => {
  // Moving on from a paused timer takes the pause out first, so it never counts as work.
  let s = st.phase === 'paused' ? resume(st, now) : st;
  const cur = s.phase === 'running' ? current(s) : undefined;
  if (cur && s.slots[i]?.part !== cur.part) s = { ...s, partOut: { ...s.partOut, [cur.part]: elapsed(s, now) } };
  if (i >= s.slots.length) return { ...s, i, phase: 'done', endsAt: undefined, endedAt: now };
  if (i > s.i) {
    const drop = restBeforeDrop(s, i);
    if (drop !== undefined) return enter(s, drop, now);
  }
  const slot = s.slots[i];
  if (i > 0 && i > s.i && slot.part !== s.slots[i - 1].part && slot.blockId !== undefined) return { ...s, i, phase: 'ready', slotStartedAt: now, endsAt: undefined, remainingMs: undefined };
  return activate(s, i, now);
};
/** The type of the set at slot idx: changed on the grid, else the plan's, else normal. */
export const typeAt = (s: RunState, idx: number): SetType => {
  const sl = s.slots[idx];
  return (sl && (s.actuals[sl.id]?.type ?? sl.plan?.type)) ?? 'normal';
};
/** A drop set follows the set before it with no rest (Hevy's rule): when slot i is a rest in a block
 * and the next set of that block is a drop set, the index of that set; else undefined. */
const restBeforeDrop = (s: RunState, i: number): number | undefined => {
  const sl = s.slots[i];
  if (sl?.kind !== 'rest' || sl.untilBoundary || !sl.blockId || sl.mode !== 'rounds') return undefined;
  let j = i;
  while (j < s.slots.length && s.slots[j].kind === 'rest' && s.slots[j].blockId === sl.blockId) j++;
  return j < s.slots.length && s.slots[j].blockId === sl.blockId && s.slots[j].kind === 'work' && typeAt(s, j) === 'drop' ? j : undefined;
};
/** Mark a set warm-up, normal, drop or to failure, from its row. Any set, done or not: the type is a label, not a number to lock. */
export const setTypeAt = (s: RunState, slotId: string, type: SetType): RunState => {
  const sl = s.slots[slotIndex(s, slotId)];
  if (!sl || sl.kind !== 'work') return s;
  return { ...s, actuals: { ...s.actuals, [slotId]: { ...(s.actuals[slotId] ?? { changes: [] }), type } } };
};

/** A block whose first slot runs on a clock — an EMOM, an AMRAP or a capped for-time, a timed
 * interval — gets the 5 s Get ready before it, as the session does: Start is tapped with the phone
 * in hand, not in position. */
export const needsLead = (sl: Slot | undefined) => !!sl && (sl.capSec !== undefined || sl.mode === 'emom' || sl.seconds !== undefined);
/** Start the block the timer is parked on: straight away, or after a Get ready when it runs on a clock. */
export const startBlock = (s: RunState, now: number): RunState => {
  if (s.phase !== 'ready') return s;
  return needsLead(current(s)) ? { ...s, phase: 'lead', slotStartedAt: now, endsAt: now + LEAD_SEC * 1000, remainingMs: undefined } : activate(s, s.i, now);
};
const activate = (st: RunState, i: number, now: number): RunState => {
  const s = st.partAt?.[st.slots[i].part] === undefined ? { ...st, partAt: { ...st.partAt, [st.slots[i].part]: elapsed(st, now) } } : st;
  const slot = s.slots[i];
  const blockStart = { ...s.blockStart };
  if (slot.blockId && blockStart[slot.blockId] === undefined) blockStart[slot.blockId] = now;
  let seconds = slot.seconds;
  if (slot.untilBoundary && slot.blockId && slot.everySec) {
    // The wait ends on its own minute's boundary. A minute that overran has none left: the next
    // minute starts at once and catches up, rather than the block quietly growing a minute.
    const into = (now - blockStart[slot.blockId]) / 1000;
    seconds = (slot.round + 1) * slot.everySec - into;
    if (seconds <= 0) return enter({ ...s, blockStart, i }, i + 1, now);
  }
  // a capped block that has run out: skip its remaining slots
  if (slot.capSec && slot.blockId && blockStart[slot.blockId] !== undefined) {
    const into = (now - blockStart[slot.blockId]) / 1000;
    if (into >= slot.capSec) return capOut({ ...s, blockStart }, slot.blockId, now, i);
  }
  let endsAt = seconds !== undefined ? now + seconds * 1000 : undefined;
  let roundAt = s.roundAt;
  if (slot.kind === 'work' && slot.blockId && roundAt?.[slot.blockId]?.[slot.round] === undefined) roundAt = { ...roundAt, [slot.blockId]: { ...roundAt?.[slot.blockId], [slot.round]: elapsed(s, now) } };
  // EMOM work ends on its minute's boundary at the latest: the next minute starts on the clock
  // whether or not Done was tapped (see nextMinute).
  const boundary = emomBoundary({ ...s, blockStart }, slot);
  if (boundary !== undefined && boundary > now) endsAt = endsAt === undefined ? boundary : Math.min(endsAt, boundary);
  return { ...s, i, phase: 'running', slotStartedAt: now, endsAt, remainingMs: undefined, blockStart, ...(roundAt ? { roundAt } : {}) };
};
/** When an EMOM work slot's minute (or interval) ends, ms; undefined for other slots and before its block starts. */
const emomBoundary = (s: RunState, sl: Slot): number | undefined => {
  if (sl.mode !== 'emom' || sl.kind !== 'work' || !sl.everySec || !sl.blockId || s.blockStart[sl.blockId] === undefined) return undefined;
  return s.blockStart[sl.blockId] + (sl.round + 1) * sl.everySec * 1000;
};
/** The work slot's EMOM minute ends on its own clock, not a countdown of the set's: shown as the
 * minute running down, with Done to log the set, rather than as timed work. */
export const minuteOnly = (sl: Slot | undefined) => !!sl && sl.mode === 'emom' && sl.kind === 'work' && sl.seconds === undefined;
/**
 * An EMOM minute ran out on its work: the set in hand and the rest of the minute's sets are logged
 * as planned (they were done; nobody taps Done 24 times in an EMOM 12), and the next minute's work
 * starts at once — its wait is already over.
 */
const nextMinute = (s: RunState, now: number): RunState => {
  const c = current(s)!;
  const actuals = { ...s.actuals };
  const blockDone = { ...s.blockDone };
  let j = s.i;
  for (; j < s.slots.length && s.slots[j].blockId === c.blockId && s.slots[j].round === c.round && !s.slots[j].untilBoundary; j++) {
    const sl = s.slots[j];
    if (sl.kind !== 'work' || actuals[sl.id]?.doneAt !== undefined) continue;
    const worked = j === s.i ? workedSeconds(s, sl, now) : undefined;
    actuals[sl.id] = { ...(actuals[sl.id] ?? { changes: [] }), doneAt: now, at: Math.round(elapsed(s, now)), ...(worked !== undefined ? { seconds: worked } : {}) };
    blockDone[c.blockId!] = (blockDone[c.blockId!] ?? 0) + 1;
  }
  if (s.slots[j]?.untilBoundary && s.slots[j].blockId === c.blockId && s.slots[j].round === c.round) j++;
  return enter({ ...s, actuals, blockDone }, minuteNow(s, c, j, now), now);
};
/**
 * Where an EMOM goes on from slot `from` when the clock is past that slot's minute — the phone was
 * asleep, so no tick came for minutes on end: the first slot of the minute the clock is in. The
 * minutes in between were not seen and are not logged. Past the last minute, the slot after the
 * block: it is over.
 */
const minuteNow = (s: RunState, c: Slot, from: number, now: number): number => {
  const began = c.blockId !== undefined ? s.blockStart[c.blockId] : undefined;
  const sl = s.slots[from];
  if (c.mode !== 'emom' || !c.everySec || began === undefined || sl?.blockId !== c.blockId) return from;
  const minute = Math.floor((now - began) / 1000 / c.everySec);
  let j = from;
  while (j < s.slots.length && s.slots[j].blockId === c.blockId && s.slots[j].round < minute) j++;
  return j;
};

/** Advance past the current slot (Done / countdown finished / skip). */
export const advance = (given: RunState, now: number, opts: { skipped?: boolean } = {}): RunState => {
  if (given.phase === 'done') return given;
  // Done on a paused timer: the pause comes out first, and a paused lead-in is still a lead-in.
  const s = given.phase === 'paused' ? resume(given, now) : given;
  if (s.phase === 'lead') return enter(s, s.i, now);
  if (s.phase === 'ready') return activate(s, s.i + 1 < s.slots.length && s.slots[s.i + 1].part === s.slots[s.i].part ? s.i + 1 : s.i, now);
  const c = current(s);
  const actuals = { ...s.actuals };
  const blockDone = { ...s.blockDone };
  if (c && !opts.skipped) {
    const worked = workedSeconds(s, c, now);
    actuals[c.id] = { ...(actuals[c.id] ?? { changes: [] }), doneAt: now, at: Math.round(elapsed(s, now)), ...(worked !== undefined ? { seconds: worked } : {}) };
    if (c.blockId && c.kind === 'work') blockDone[c.blockId] = (blockDone[c.blockId] ?? 0) + 1;
  }
  const { detour, ...st } = { ...s, actuals, blockDone };
  const out = c ? extendAmrap(st, c) : st;
  // A countdown started from its row is over: back to where the timer was.
  const to = detour && c && detour.at === c.id ? slotIndex(out, detour.to) : -1;
  return enter(out, to > s.i ? to : s.i + 1, now);
};

/** Plain rep work: a count of reps and nothing else to set or log — no load, no clock, no metres. */
const plainReps = (sl: Slot) => sl.kind === 'work' && sl.step.kind === 'exercise' && sl.step.forMode === 'reps' && sl.seconds === undefined && !hasLoad(sl.step.exercise) && sl.step.target === undefined && sl.step.incline === undefined && extraLogs(sl.step).length === 0;
/**
 * The round slot `i` is in, when it is ticked whole (review D17): an AMRAP's or an EMOM's round of
 * plain rep work — Cindy's 5 pull-ups, 10 push-ups, 15 squats — is one card with one button, not a
 * tap per exercise. The indices of the round's work slots; undefined for any other slot, and for a
 * round with a load, timed work or a rest inside it, which stays step by step.
 */
export const roundSlots = (s: RunState, i = s.i): number[] | undefined => {
  const c = s.slots[i];
  if (!c || c.kind !== 'work' || !c.blockId || (c.mode !== 'amrap' && c.mode !== 'emom')) return undefined;
  const out: number[] = [];
  for (const [j, sl] of s.slots.entries()) {
    if (sl.blockId !== c.blockId || sl.round !== c.round) continue;
    if (sl.kind === 'rest') {
      if (sl.untilBoundary || sl.step.id === `${c.blockId}:between`) continue;
      return undefined;
    }
    if (!plainReps(sl)) return undefined;
    out.push(j);
  }
  return out;
};
/** "Round n done": every exercise left in the running round is done, in one tap. On any other slot, Done. */
export const advanceRound = (s: RunState, now: number): RunState => {
  const c = current(s);
  if (!c || (s.phase !== 'running' && s.phase !== 'paused') || !roundSlots(s)) return advance(s, now);
  let st = s;
  do st = advance(st, now);
  while (st.phase === 'running' && st.slots[st.i]?.kind === 'work' && st.slots[st.i].blockId === c.blockId && st.slots[st.i].round === c.round);
  return st;
};
/** Work slots a round of the block has now: the exercises still in the session. */
const perRound = (s: RunState, blockId: string) => {
  const last = s.slots.findLast(sl => sl.blockId === blockId && sl.kind === 'work');
  return last ? s.slots.filter(sl => sl.blockId === blockId && sl.kind === 'work' && sl.round === last.round).length : 0;
};
/**
 * The AMRAP just left on its cap, when its rounds were ticked whole: the round the cap cut short
 * (0-based) and the reps a whole round has, for the one question "reps into round n". Asked at the
 * gate that follows; at the end of the session the result sheet asks. Undefined otherwise.
 */
export const cappedRound = (s: RunState): { blockId: string; round: number; reps: number; extra: number } | undefined => {
  if (s.phase !== 'ready' || s.i <= 0) return undefined;
  const prev = s.slots[s.i - 1];
  if (prev.mode !== 'amrap' || !prev.blockId || !s.capped?.includes(prev.blockId)) return undefined;
  const last = s.slots.findLastIndex(sl => sl.blockId === prev.blockId && sl.kind === 'work');
  const round = last >= 0 ? roundSlots(s, last) : undefined;
  if (!round) return undefined;
  const per = perRound(s, prev.blockId) || 1;
  const reps = round.reduce((t, j) => t + (s.slots[j].step.kind === 'exercise' ? s.slots[j].step.forValue : 0), 0);
  return { blockId: prev.blockId, round: Math.floor((s.blockDone[prev.blockId] ?? 0) / per), reps, extra: s.extraReps?.[prev.blockId] ?? 0 };
};
/** The reps done into the round an AMRAP's cap cut short. */
export const setExtraReps = (s: RunState, blockId: string, reps: number): RunState => ({ ...s, extraReps: { ...s.extraReps, [blockId]: Math.max(0, Math.round(reps)) } });

/** The work a set's time says something about: a countdown (a plank, a 40 s interval), a max
 * effort, a distance or a calorie count. A set of reps is left out — its time is mostly the rest
 * before the tick — and so is a follow-along video segment. */
export const timesWork = (sl: Slot) => sl.kind === 'work' && sl.step.kind === 'exercise' && sl.step.forMode !== 'segment' && (sl.seconds !== undefined || sl.step.forMode === 'max' || sl.step.forMode === 'meters' || sl.step.forMode === 'calories');

/** Seconds spent on the running slot, pauses out: for a countdown, as long as it ran — the whole
 * interval when it ran out, less when it was ended early. Undefined for work whose time says
 * nothing, and for a set done the moment it began (ticked straight after its rest). */
const workedSeconds = (s: RunState, c: Slot, now: number): number | undefined => {
  if (!timesWork(c) || s.phase !== 'running') return undefined;
  const spent = Math.max(0, (now - s.slotStartedAt) / 1000);
  const sec = Math.round(c.seconds !== undefined ? Math.min(c.seconds, spent) : spent);
  return sec > 0 ? sec : undefined;
};

/** Leaving the last expanded round of a capped amrap before its cap: add one more round (and the
 * rest before it), copied from the round just run so drops and swaps carry. */
const extendAmrap = (s: RunState, c: Slot): RunState => {
  if (c.mode !== 'amrap' || !c.capSec || !c.blockId || s.slots[s.i + 1]?.blockId === c.blockId) return s;
  const round = c.round + 1;
  const rounds = Math.max(c.rounds, round + 1);
  const serial = (id: string) => Number(id.slice(id.lastIndexOf('#') + 1));
  let n = s.slots.reduce((m, sl) => Math.max(m, serial(sl.id)), -1) + 1;
  const copy = (sl: Slot): Slot => ({ ...sl, id: `${sl.id.slice(0, sl.id.lastIndexOf('#'))}#${n++}`, round, rounds });
  const between = s.slots.find(sl => sl.blockId === c.blockId && sl.step.id === `${c.blockId}:between`);
  const last = s.slots.filter(sl => sl.blockId === c.blockId && sl.round === c.round && sl.step.id !== `${c.blockId}:between`);
  const added = [...(between ? [{ ...copy(between), round: c.round }] : []), ...last.map(copy)];
  return { ...s, slots: [...s.slots.slice(0, s.i + 1), ...added, ...s.slots.slice(s.i + 1)] };
};

/** Countdown expiry check; call from the tick. */
export const tick = (s: RunState, now: number): RunState => {
  // The session's lead-in, or the Get ready before a block started on a clock.
  if (s.phase === 'lead' && s.endsAt !== undefined && now >= s.endsAt) return enter(s, s.i, now);
  const c = current(s);
  if (s.phase === 'running' && s.endsAt !== undefined && now >= s.endsAt) {
    const boundary = c ? emomBoundary(s, c) : undefined;
    if (boundary !== undefined && now >= boundary) return nextMinute(s, now);
    // An EMOM's wait that ran out minutes ago: on to the minute the clock is in.
    const to = c?.untilBoundary ? minuteNow(s, c, s.i + 1, now) : s.i + 1;
    return to > s.i + 1 ? enter(s, to, now) : advance(s, now);
  }
  // amrap / fortime cap reached mid-slot
  if (s.phase === 'running' && c?.capSec && c.blockId && s.blockStart[c.blockId] !== undefined && (now - s.blockStart[c.blockId]) / 1000 >= c.capSec) return capOut(s, c.blockId, now);
  return s;
};
/** The block's cap has run out: what is left of it is skipped, and it is marked as capped. */
const capOut = (s: RunState, blockId: string, now: number, from = s.i): RunState => {
  let j = from;
  while (j < s.slots.length && s.slots[j].blockId === blockId) j++;
  return enter({ ...s, capped: s.capped?.includes(blockId) ? s.capped : [...(s.capped ?? []), blockId] }, j, now);
};

/** End the running block here, in one tap: what is left of it is skipped and the next block's gate
 * (or the end of the session) comes up. Cutting a circuit short is one tap, not one per station. */
export const endBlock = (s: RunState, now: number): RunState => {
  const c = current(s);
  if (!c?.blockId || (s.phase !== 'running' && s.phase !== 'paused')) return s;
  let j = s.i;
  while (j < s.slots.length && s.slots[j].blockId === c.blockId) j++;
  return enter({ ...s, endedEarly: [...(s.endedEarly ?? []), c.blockId] }, j, now);
};

export const pause = (s: RunState, now: number): RunState => (s.phase === 'running' || s.phase === 'lead' ? { ...s, phase: 'paused', pausedFrom: s.phase, pausedAt: now, remainingMs: s.endsAt !== undefined ? Math.max(0, s.endsAt - now) : undefined } : s);
export const resume = (s: RunState, now: number): RunState => {
  if (s.phase !== 'paused' || s.pausedAt === undefined) return s;
  const gap = now - s.pausedAt;
  // A run paused before pausedFrom was kept: the lead-in is the only pause before any block starts.
  const wasLead = s.pausedFrom ? s.pausedFrom === 'lead' : s.i === 0 && Object.keys(s.blockStart ?? {}).length === 0 && s.remainingMs !== undefined && s.slotStartedAt === s.startedAt;
  const block = current(s)?.blockId;
  const blockStart = block !== undefined && s.blockStart[block] !== undefined ? { ...s.blockStart, [block]: s.blockStart[block] + gap } : s.blockStart;
  return { ...s, blockStart, phase: wasLead ? 'lead' : 'running', pausedAt: undefined, pausedFrom: undefined, pausedMs: s.pausedMs + gap, slotStartedAt: s.slotStartedAt + gap, endsAt: s.remainingMs !== undefined ? now + s.remainingMs : undefined, remainingMs: undefined };
};

/** Go back one slot (restarts its countdown). The step gone back to is no longer done until it is
 * done again, so an AMRAP round is not counted twice. */
export const back = (s: RunState, now: number): RunState => {
  if (s.i <= 0 || s.phase === 'lead' || s.phase === 'done') return s;
  const prev = s.slots[s.i - 1];
  // A capped block whose cap has passed is over: its set is not reopened, since the block would be
  // skipped at once and the next one started without its gate.
  const began = prev.blockId !== undefined ? s.blockStart[prev.blockId] : undefined;
  if (prev.capSec && began !== undefined && prev.blockId !== current(s)?.blockId && (now - began) / 1000 >= prev.capSec) return s;
  const out = enter(prev.kind === 'work' ? reopenSet(s, prev.id) : s, s.i - 1, now);
  const from = s.slots[s.i]?.part;
  if (from === undefined || prev.part >= from) return out;
  // Back into the part before: it is open again and the part left has not begun, so a for-time
  // score counts the time since once, in the part gone back to.
  const partAt = { ...out.partAt };
  const partOut = { ...out.partOut };
  const blockStart = { ...out.blockStart };
  for (const k of Object.keys(partOut)) if (Number(k) >= prev.part) delete partOut[Number(k)];
  for (const k of Object.keys(partAt)) if (Number(k) > prev.part) delete partAt[Number(k)];
  for (const sl of out.slots) if (sl.part > prev.part && sl.blockId !== undefined) delete blockStart[sl.blockId];
  return { ...out, partAt, partOut, blockStart };
};

/**
 * Lengthen (or, with a negative `by`, shorten) the rest that is counting down, running or paused:
 * the timer's −15 s / +15 s and the Lock Screen's +15 s. The slot's length moves with it, so the
 * ring and the overall progress stay true. A rest shortened past now ends on the next tick. A work
 * slot, a user-paced step and an EMOM's wait (the minute's clock, not a rest) are left alone.
 */
export const extendRest = (s: RunState, now: number, by: number): RunState => {
  const c = current(s);
  if (!c || c.kind !== 'rest' || c.untilBoundary || c.seconds === undefined) return s;
  const left = s.phase === 'running' && s.endsAt !== undefined ? s.endsAt - now : s.phase === 'paused' && s.remainingMs !== undefined ? s.remainingMs : undefined;
  if (left === undefined) return s;
  const nextLeft = Math.max(0, left + by * 1000);
  const moved = (nextLeft - left) / 1000;
  const slots = s.slots.map((sl, i) => (i === s.i ? { ...sl, seconds: Math.max(0, (sl.seconds ?? 0) + moved) } : sl));
  return s.phase === 'running' ? { ...s, slots, endsAt: now + nextLeft } : { ...s, slots, remainingMs: nextLeft };
};

/** Change the load/speed of the current work step; logged with the time into the slot. */
export const adjust = (s: RunState, now: number, target: number): RunState => {
  const c = current(s);
  if (!c || c.kind !== 'work') return s;
  const a = s.actuals[c.id] ?? { changes: [] };
  const atSec = Math.round((now - s.slotStartedAt) / 1000);
  return { ...s, actuals: { ...s.actuals, [c.id]: { ...a, target, changes: [...a.changes, { atSec, target }] } } };
};
/** Change the incline of the current treadmill step; carried forward like a load change. */
export const adjustIncline = (s: RunState, incline: number): RunState => {
  const c = current(s);
  if (!c || c.kind !== 'work') return s;
  return { ...s, actuals: { ...s.actuals, [c.id]: { ...(s.actuals[c.id] ?? { changes: [] }), incline } } };
};
/**
 * Change a step that has not come round yet, from the overview. The load lands on the step's
 * first slot from here on, and effectiveTarget's backward scan carries it to every later round —
 * so setting the bench from the overview at block one holds when block three arrives.
 */
const firstUpcoming = (s: RunState, stepId: string) => s.slots.findIndex((sl, i) => i >= s.i && sl.step.id === stepId && sl.kind === 'work');
export const adjustStep = (s: RunState, stepId: string, target: number): RunState => {
  const idx = firstUpcoming(s, stepId);
  if (idx < 0) return s;
  const id = s.slots[idx].id;
  const a = s.actuals[id] ?? { changes: [] };
  return { ...s, actuals: { ...s.actuals, [id]: { ...a, target, changes: [...a.changes, { atSec: 0, target }] } } };
};
export const adjustStepIncline = (s: RunState, stepId: string, incline: number): RunState => {
  const idx = firstUpcoming(s, stepId);
  if (idx < 0) return s;
  const id = s.slots[idx].id;
  return { ...s, actuals: { ...s.actuals, [id]: { ...(s.actuals[id] ?? { changes: [] }), incline } } };
};

export const setReps = (s: RunState, reps: number): RunState => {
  const c = current(s);
  if (!c || c.kind !== 'work') return s;
  return { ...s, actuals: { ...s.actuals, [c.id]: { ...(s.actuals[c.id] ?? { changes: [] }), reps } } };
};

export type Amount = 'meters' | 'calories';
/** The metres or calories done on the running step, when not what the plan said. `field` picks one
 * when the step records both; the first it records otherwise. */
export const setAmount = (s: RunState, value: number, field?: Amount): RunState => {
  const c = current(s);
  return c ? setAmountAt(s, c.id, value, field) : s;
};
/** The fields a step's amounts go in: metres and/or calories for a step done for either, or set to
 * log them (`amountsOf`); none for other work. */
export const amountFields = (sl: Slot | undefined): Amount[] => (sl?.kind === 'work' && sl.step.kind === 'exercise' ? amountsOf(sl.step) : []);
/** The first of `amountFields`. */
export const amountField = (sl: Slot | undefined): Amount | undefined => amountFields(sl)[0];
/** Whether a set asks for the reps done: see `countsReps`. */
export const repsField = (sl: Slot | undefined) => sl?.kind === 'work' && sl.step.kind === 'exercise' && countsReps(sl.step);
/** What a set did in metres or calories (`field`, else the first it records): changed on the card or
 * the grid, else the plan's distance or calories. A timed piece on a machine has no plan for it, so
 * only what was entered. */
export const amountAt = (s: RunState, sl: Slot, field?: Amount): number | undefined => {
  const f = field ?? amountField(sl);
  if (!f || !amountFields(sl).includes(f) || sl.step.kind !== 'exercise') return undefined;
  return s.actuals[sl.id]?.[f] ?? (sl.step.forMode === f ? sl.step.forValue : undefined);
};

// ── the set grid ──
const slotIndex = (s: RunState, slotId: string) => s.slots.findIndex(sl => sl.id === slotId);
/** Change the load of one set from its row: the running set as `adjust` does, a set still to come
 * as if set ahead, a done set only after it has been un-ticked. */
export const adjustAt = (s: RunState, now: number, slotId: string, target: number): RunState => {
  const idx = slotIndex(s, slotId);
  const sl = s.slots[idx];
  if (!sl || sl.kind !== 'work' || s.actuals[slotId]?.doneAt !== undefined) return s;
  if (idx === s.i) return adjust(s, now, target);
  const a = s.actuals[slotId] ?? { changes: [] };
  return { ...s, actuals: { ...s.actuals, [slotId]: { ...a, target, changes: [...a.changes, { atSec: 0, target }] } } };
};
/** Reps for one set from its row. A done set is locked like its load. */
export const setRepsAt = (s: RunState, slotId: string, reps: number): RunState => {
  const sl = s.slots[slotIndex(s, slotId)];
  if (!sl || sl.kind !== 'work' || s.actuals[slotId]?.doneAt !== undefined) return s;
  return { ...s, actuals: { ...s.actuals, [slotId]: { ...(s.actuals[slotId] ?? { changes: [] }), reps } } };
};
/** Metres or calories (`field`, else the first the step records) for one set from its row. A done
 * set is locked like its reps. */
export const setAmountAt = (s: RunState, slotId: string, value: number, field?: Amount): RunState => {
  const sl = s.slots[slotIndex(s, slotId)];
  const f = field ?? amountField(sl);
  if (!f || !amountFields(sl).includes(f) || s.actuals[slotId]?.doneAt !== undefined) return s;
  return { ...s, actuals: { ...s.actuals, [slotId]: { ...(s.actuals[slotId] ?? { changes: [] }), [f]: value } } };
};
/** Only rest stands between the cursor and slot idx, inside one block: the set after the rest. */
const onlyRestBefore = (s: RunState, idx: number) => idx > s.i && s.slots.slice(s.i, idx).every(sl => sl.kind === 'rest' && sl.blockId === s.slots[idx].blockId);
/** The tick on a set row. The running set is Done (advance). The set after a rest ends the rest
 * early and is done in the same tap — people start before the rest runs out. A countdown after a
 * rest only starts: it has not run, so there is nothing to log. A set passed without
 * a tick (skipped, or un-ticked to fix its weight) is logged where it is and the cursor stays put.
 * A countdown passed without running is the same as the one after a rest: it starts, and the timer
 * goes back to where it was when it is over. Un-ticked after it ran, it is logged with the time it
 * ran. Outside the part the timer is in it cannot be started, so the tick does nothing. */
export const completeSet = (s: RunState, now: number, slotId: string): RunState => {
  const idx = slotIndex(s, slotId);
  const sl = s.slots[idx];
  if (!sl || sl.kind !== 'work' || s.actuals[slotId]?.doneAt !== undefined) return s;
  if (s.phase !== 'running' && s.phase !== 'paused' && idx >= s.i) return s;
  if (idx === s.i) return advance(s, now);
  if (onlyRestBefore(s, idx)) {
    let st = s;
    while (st.i < idx) st = advance(st, now, { skipped: true });
    if (sl.seconds !== undefined) return st;
    return st.i === idx ? advance(st, now) : st;
  }
  if (idx > s.i) return s;
  if (sl.seconds !== undefined && s.actuals[slotId]?.seconds === undefined) {
    const cur = current(s);
    if (!cur || cur.part !== sl.part || (s.phase !== 'running' && s.phase !== 'paused')) return s;
    return { ...enter(s, idx, now), detour: { at: sl.id, to: cur.id } };
  }
  const blockDone = sl.blockId ? { ...s.blockDone, [sl.blockId]: (s.blockDone[sl.blockId] ?? 0) + 1 } : s.blockDone;
  return { ...s, blockDone, actuals: { ...s.actuals, [slotId]: { ...(s.actuals[slotId] ?? { changes: [] }), doneAt: now, at: Math.round(elapsed(s, now)) } } };
};
/** Un-tick a done set so its weight and reps can be put right. It is not logged until ticked again.
 * The time it ran is kept for then: a countdown that ran is not run again to be ticked. */
export const reopenSet = (s: RunState, slotId: string): RunState => {
  const sl = s.slots[slotIndex(s, slotId)];
  const a = s.actuals[slotId];
  if (!sl || a?.doneAt === undefined) return s;
  const rest = { ...a };
  delete rest.doneAt;
  delete rest.at;
  const blockDone = sl.blockId ? { ...s.blockDone, [sl.blockId]: Math.max(0, (s.blockDone[sl.blockId] ?? 0) - 1) } : s.blockDone;
  return { ...s, blockDone, actuals: { ...s.actuals, [slotId]: rest } };
};

/** Last time's numbers into a set that is not done yet: its load and its reps, either or both. */
export const fillSet = (s: RunState, now: number, slotId: string, set: SetResult): RunState => {
  let st = s;
  if (set.load !== undefined) st = adjustAt(st, now, slotId, set.load);
  if (set.reps !== undefined) st = setRepsAt(st, slotId, set.reps);
  if (set.meters !== undefined) st = setAmountAt(st, slotId, set.meters, 'meters');
  if (set.calories !== undefined) st = setAmountAt(st, slotId, set.calories, 'calories');
  return st;
};

/** A set whose reps the plan leaves open — a range (8–12), a max, or reps-plus — in a block that is
 * one exercise done for sets. */
const openReps = (s: RunState, sl: Slot) =>
  sl.kind === 'work' &&
  sl.step.kind === 'exercise' &&
  sl.plan?.reps === undefined &&
  (sl.step.forMax !== undefined || sl.step.forMode === 'max' || sl.step.forMode === 'amrap') &&
  !!sl.blockId &&
  s.slots.every(x => x.blockId !== sl.blockId || x.kind !== 'work' || x.step.id === sl.step.id);
/**
 * Fill the reps of every open set still to come from last time's matching set (`last` gets the
 * step and the set's round), so the grid starts on what was done rather than on the bottom of the
 * range. A set with reps already set is left alone.
 */
export const prefillReps = (s: RunState, last: (step: ExerciseStep, round: number) => number | undefined): RunState => {
  const actuals = { ...s.actuals };
  let changed = false;
  for (const sl of s.slots) {
    if (!openReps(s, sl) || sl.step.kind !== 'exercise') continue;
    const a = actuals[sl.id];
    if (a?.doneAt !== undefined || a?.reps !== undefined) continue;
    const reps = last(sl.step, sl.round);
    if (reps === undefined) continue;
    actuals[sl.id] = { ...(a ?? { changes: [] }), reps };
    changed = true;
  }
  return changed ? { ...s, actuals } : s;
};

/**
 * One more set of a straight-set block, "+ Add set" under its last set: a copy of the last set with
 * its weight and reps, after it, behind the block's rest between sets when it has one. Every slot of
 * the block counts one more round. Added once the last set is done (the timer is on the next part,
 * nothing run there yet), the set goes in before it with no rest and the timer goes back to it.
 * Ported from `Runner.addSet` in the iOS app.
 */
/** Whether "+ Add set" can add to this block now: a straight-set block not yet left behind. */
export const canAddSet = (s: RunState, blockId: string): boolean => {
  if (s.phase === 'done' || s.phase === 'lead') return false;
  const work = s.slots.flatMap((sl, i) => (sl.blockId === blockId && sl.kind === 'work' ? [i] : []));
  const last = work[work.length - 1];
  return last !== undefined && s.slots[last].mode === 'rounds' && s.i <= last + 1 && work.every(i => s.slots[i].step.id === s.slots[last].step.id);
};

export const addSet = (s: RunState, now: number, blockId: string): RunState => {
  if (!canAddSet(s, blockId)) return s;
  const work = s.slots.flatMap((sl, i) => (sl.blockId === blockId && sl.kind === 'work' ? [i] : []));
  const last = work[work.length - 1];
  const behind = last < s.i;
  const base = (id: string) => (id.includes('#') ? id.slice(0, id.lastIndexOf('#')) : id);
  let n = s.slots.reduce((m, sl) => Math.max(m, sl.id.includes('#') ? Number(sl.id.slice(sl.id.lastIndexOf('#') + 1)) : -1), -1) + 1;
  const from = s.slots[last];
  const inserted: Slot[] = [];
  const r = behind ? -1 : s.slots.findLastIndex((sl, i) => i < last && sl.blockId === blockId && sl.kind === 'rest' && !sl.untilBoundary);
  if (r >= 0) inserted.push({ ...s.slots[r], id: `${base(s.slots[r].id)}#${n++}`, round: from.round, seconds: slotSeconds(s.slots[r].step) });
  // Its weight and reps, not its type: one more drop set or warm-up is not what was asked for.
  const plan = from.plan && (from.plan.reps !== undefined || from.plan.load !== undefined) ? { reps: from.plan.reps, load: from.plan.load } : undefined;
  const set: Slot = { ...from, id: `${base(from.id)}#${n++}`, round: from.round + 1, plan };
  inserted.push(set);
  const was = s.actuals[from.id];
  const a: Actual = { changes: [] };
  const target = effectiveTarget(s, last);
  if (target !== undefined) {
    a.target = target;
    a.changes = [{ atSec: 0, target }];
  }
  if (from.step.kind === 'exercise' && (from.step.forMode === 'reps' || from.step.forMode === 'amrap' || from.step.forMode === 'max')) {
    const reps = was?.reps ?? (from.step.forMode === 'reps' ? from.step.forValue : undefined);
    if (reps !== undefined) a.reps = reps;
  }
  if (was?.meters !== undefined) a.meters = was.meters;
  if (was?.calories !== undefined) a.calories = was.calories;
  if (was?.incline !== undefined) a.incline = was.incline;
  const slots = [...s.slots.slice(0, last + 1), ...inserted, ...s.slots.slice(last + 1)].map(sl => (sl.blockId === blockId ? { ...sl, rounds: from.rounds + 1 } : sl));
  const out: RunState = { ...s, slots, actuals: { ...s.actuals, [set.id]: a } };
  return behind ? back({ ...out, i: out.i + inserted.length }, now) : out;
};

/** Drop a step for the rest of the session: remove every remaining slot of it. */
export const drop = (s: RunState, now: number, stepId: string): RunState => {
  const c = current(s);
  const slots = s.slots.filter((sl, idx) => idx < s.i || sl.step.id !== stepId);
  // Nothing of it left to run (every set done): nothing is dropped, and nothing counts as missed.
  if (slots.length === s.slots.length) return s;
  const st = { ...s, slots, dropped: [...s.dropped, stepId] };
  return c?.step.id === stepId ? stayPut(s, st, now) : st;
};
/**
 * The slot in hand changed under the cursor (dropped or swapped). Parked at a block's gate, the
 * gate stays: the block has not started, and a machine found taken is found at the gate. Paused, it
 * stays paused. Running, the slot starts again.
 */
const stayPut = (was: RunState, st: RunState, now: number): RunState => {
  if (was.phase === 'ready' || was.phase === 'lead') return st.i >= st.slots.length ? { ...st, phase: 'done', endsAt: undefined, endedAt: now } : st;
  const out = enter(st, st.i, now);
  return was.phase === 'paused' && out.phase === 'running' ? pause(out, now) : out;
};

/** A swap drops the plan's loads (they were for the planned exercise) but keeps its reps and the set's type. */
const keptOnSwap = (plan: SetPlan | undefined): SetPlan | undefined =>
  plan && (plan.reps !== undefined || plan.type !== undefined) ? { ...(plan.reps !== undefined ? { reps: plan.reps } : {}), ...(plan.type ? { type: plan.type } : {}) } : undefined;

/**
 * Swap the exercise of a step for another, from the current slot to the end of the session.
 * The machine Nick planned for is taken, so the session carries on with what is free — rounds
 * already done keep the exercise they were done with.
 */
export const swap = (s: RunState, now: number, stepId: string, to: ExerciseRef, target?: number): RunState => {
  const c = current(s);
  const slots = s.slots.map((sl, idx) => {
    if (idx < s.i || sl.step.id !== stepId || sl.step.kind !== 'exercise') return sl;
    // The plan's loads were for the planned exercise; the swap's target stands in for them.
    return { ...sl, step: { ...sl.step, exercise: to, target }, plan: keptOnSwap(sl.plan) };
  });
  const st = { ...s, slots };
  return c?.step.id === stepId ? stayPut(s, st, now) : st;
};

/**
 * Re-plan the session around an edited runsheet (specs/unified-editing.md). What is done or running
 * stays exactly as it is, actuals included — the running block's later rounds too; every item after
 * it is rebuilt from the edited sheet in the sheet's order, so the next block's rounds, rest,
 * durations and order can change mid-session. Parked at a block gate, the parked block counts as
 * still to come. Drops, swaps and loads set ahead carry into the rebuilt slots; an item already
 * passed is never run again, wherever the edit moved it.
 */
export const replan = (s: RunState, r: Runsheet, now: number): RunState => {
  if (s.phase === 'done') return s;
  const cur = current(s);
  let keptCount = 0;
  if (s.phase === 'ready' || (s.phase === 'lead' && s.i > 0)) keptCount = s.i;
  else if (s.phase !== 'lead' && cur) {
    const end = s.slots.findIndex(sl => sl.part > cur.part);
    keptCount = end < 0 ? s.slots.length : end;
  }
  const kept = s.slots.slice(0, keptCount);
  const old = s.slots.slice(keptCount);
  const itemOf = (sl: Slot) => sl.blockId ?? sl.step.id;
  const passed = new Set(kept.map(itemOf));
  // What the old tail knew that the sheet does not: swapped exercises and loads set ahead.
  const was = new Map<string, Step>();
  const ahead = new Map<string, Actual>();
  for (const sl of old) {
    if (sl.step.kind === 'exercise' && !was.has(sl.step.id)) was.set(sl.step.id, sl.step);
    const a = s.actuals[sl.id];
    if (a && !a.doneAt && !ahead.has(sl.step.id)) ahead.set(sl.step.id, a);
  }
  const serial = (id: string) => Number(id.slice(id.lastIndexOf('#') + 1));
  let n = kept.reduce((m, sl) => Math.max(m, serial(sl.id)), -1) + 1;
  const base = (kept[kept.length - 1]?.part ?? -1) + 1;
  const partOf = new Map<number, number>();
  const actuals = { ...s.actuals };
  for (const sl of old) delete actuals[sl.id];
  const tail: Slot[] = [];
  for (const sl of expand(r, s.dropped)) {
    if (passed.has(itemOf(sl))) continue;
    if (!partOf.has(sl.part)) partOf.set(sl.part, base + partOf.size);
    const id = `${sl.id.slice(0, sl.id.lastIndexOf('#'))}#${n++}`;
    let step = sl.step;
    const w = was.get(step.id);
    let plan = sl.plan;
    if (step.kind === 'exercise' && w?.kind === 'exercise' && w.exercise.key !== step.exercise.key) {
      step = { ...step, exercise: w.exercise, target: w.target };
      plan = keptOnSwap(plan);
    }
    const a = ahead.get(step.id);
    if (a && !tail.some(t => t.step.id === step.id)) actuals[id] = a;
    tail.push({ ...sl, id, step, plan, part: partOf.get(sl.part)! });
  }
  const parts = base + partOf.size;
  const st = { ...s, slots: [...kept, ...tail].map(sl => ({ ...sl, parts })), actuals };
  return (s.phase === 'ready' || s.phase === 'lead') && s.i > 0 && tail.length === 0 ? enter({ ...st, phase: 'ready' }, s.i, now) : st;
};

/** One id per session, so logging it at the end and saving its result sheet is one row, not two. */
export const sessionId = (s: RunState) => `s-${Math.round(s.startedAt).toString(36)}-run`;

export const finish = (st: RunState, now: number): RunState => {
  // Finished while paused: the pause is not workout time.
  const s = st.phase === 'paused' ? resume(st, now) : st;
  const cur = s.phase === 'running' ? current(s) : undefined;
  const partOut = cur && s.partOut?.[cur.part] === undefined ? { ...s.partOut, [cur.part]: elapsed(s, now) } : s.partOut;
  return { ...s, phase: 'done', endedAt: now, endsAt: undefined, ...(partOut ? { partOut } : {}) };
};

/** The load in force at slot index idx: walking back through the rounds of the same step with the
 * same exercise, the first adjustment or prescribed set load met, else the step's target. So an
 * adjustment carries to later rounds until a round that prescribes a load of its own (a pyramid's
 * next step), and that round's load carries on in turn. A round prescribing the load the adjusted
 * round was planned at (straight sets) takes the adjustment. A swap starts afresh from its target. */
const sameWork = (a: Slot, b: Slot) => a.step.id === b.step.id && (a.step.kind !== 'exercise' || b.step.kind !== 'exercise' || a.step.exercise.key === b.step.exercise.key);
const loadAt = (s: RunState, idx: number, adjusted: boolean): number | undefined => {
  const slot = s.slots[idx];
  if (!slot) return undefined;
  const type = typeAt(s, idx);
  // A warm-up's or a drop set's load is its own: the working sets after it keep theirs.
  const own = (j: number) => {
    const kind = j === idx ? type : typeAt(s, j);
    return sameWork(s.slots[j], slot) && (j === idx || !((kind === 'warmup' || kind === 'drop') && kind !== type));
  };
  for (let j = idx; j >= 0; j--) {
    if (!own(j)) continue;
    const sl = s.slots[j];
    const t = adjusted ? s.actuals[sl.id]?.target : undefined;
    if (t !== undefined) return t;
    const p = sl.plan?.load;
    if (p === undefined) continue;
    if (!adjusted) return p;
    for (let k = j - 1; k >= 0; k--) {
      const a = own(k) ? s.actuals[s.slots[k].id]?.target : undefined;
      if (a !== undefined) return loadAt(s, k, false) === p ? a : p;
    }
    return p;
  }
  return slot.step.kind === 'exercise' ? slot.step.target : undefined;
};
export const effectiveTarget = (s: RunState, idx: number): number | undefined => loadAt(s, idx, true);
export const effectiveIncline = (s: RunState, idx: number): number | undefined => {
  const slot = s.slots[idx];
  if (!slot) return undefined;
  for (let j = idx; j >= 0; j--) {
    const sl = s.slots[j];
    if (!sameWork(sl, slot)) continue;
    const t = s.actuals[sl.id]?.incline;
    if (t !== undefined) return t;
  }
  return slot.step.kind === 'exercise' ? slot.step.incline : undefined;
};
/** Everything a slot's step resolved to: the last adjusted target (from this or an earlier round) or the plan. */
export const targetOf = (s: RunState, slot: Slot): number | undefined => effectiveTarget(s, s.slots.findIndex(x => x.id === slot.id));
/** What a step will be lifted at when it next comes round, for the overview. */
export const plannedTarget = (s: RunState, stepId: string): number | undefined => {
  const idx = s.slots.findIndex((sl, i) => i >= s.i && sl.step.id === stepId);
  return idx < 0 ? undefined : effectiveTarget(s, idx);
};
export const plannedIncline = (s: RunState, stepId: string): number | undefined => {
  const idx = s.slots.findIndex((sl, i) => i >= s.i && sl.step.id === stepId);
  return idx < 0 ? undefined : effectiveIncline(s, idx);
};
/** Estimated length of a slot in seconds, for overall progress. */
export const slotEstimate = (slot: Slot) => slot.seconds ?? estimate(slot.step);
/** Fraction of the whole session done, weighted by slot length, including progress through the current slot. */
export const overall = (s: RunState, now: number): number => {
  const total = s.slots.reduce((t, sl) => t + slotEstimate(sl), 0) || 1;
  if (s.phase === 'done') return 1;
  let done = 0;
  for (let j = 0; j < s.i; j++) done += slotEstimate(s.slots[j]);
  const c = current(s);
  if (c && (s.phase === 'running' || s.phase === 'paused')) {
    const cl = clock(s, now);
    const est = slotEstimate(c);
    done += cl.left !== undefined && c.seconds ? est * (1 - cl.left / c.seconds) : Math.min(est, cl.spent);
  }
  return Math.min(1, done / total);
};

/**
 * The session's blocks as shares of the whole, by the same slot lengths `overall` counts, so a
 * bar's fill crosses each cut as a block ends (Nick, 25 Dec 2026). Loose steps in a row are one
 * share; a loose rest on its own joins the block before it (the first, the one after). Empty with
 * nothing to time. iOS: `Runner.segments`, which draws the timer's bar.
 */
export const segments = (s: RunState): number[] => {
  const groups: { block?: string; weight: number; restOnly: boolean }[] = [];
  for (const sl of s.slots) {
    const last = groups[groups.length - 1];
    if (last && last.block === sl.blockId) {
      last.weight += slotEstimate(sl);
      last.restOnly = last.restOnly && sl.kind === 'rest';
    } else groups.push({ block: sl.blockId, weight: slotEstimate(sl), restOnly: sl.kind === 'rest' });
  }
  const out: number[] = [];
  let carry = 0;
  for (const g of groups) {
    if (g.block === undefined && g.restOnly) {
      if (out.length) out[out.length - 1] += g.weight;
      else carry += g.weight;
    } else {
      out.push(g.weight + carry);
      carry = 0;
    }
  }
  if (!out.length && carry > 0) out.push(carry);
  const total = out.reduce((t, x) => t + x, 0);
  return total > 0 ? out.map(x => x / total) : [];
};

/** How full each segment is, 0…1, when the whole is `overall` done. */
export const segmentFills = (shares: number[], done: number): number[] => {
  let start = 0;
  return shares.map(w => {
    const fill = w > 0 ? Math.min(1, Math.max(0, (done - start) / w)) : done >= start ? 1 : 0;
    start += w;
    return fill;
  });
};

/** Build the result to log. Score follows the runsheet's score type: time = session elapsed, rounds = AMRAP rounds + reps. */
export const toResult = (s: RunState, r: Runsheet, now: number): SessionResult => {
  const type = scoreType(r);
  const durationSec = Math.round(elapsed(s, now));
  const steps = new Map<string, StepResult>();
  // Success feeds the progression rules, so only a step under a rule has one: an unrelated workout
  // doing the same lift must not break its fail streak.
  const ruled = (slot: Slot) => (r.items.find((i): i is Block => i.kind === 'block' && i.id === slot.blockId)?.progression ?? r.progression) !== undefined;
  for (const [idx, slot] of s.slots.entries()) {
    if (slot.kind !== 'work' || slot.step.kind !== 'exercise') continue;
    const a = s.actuals[slot.id];
    if (!a?.doneAt) continue;
    // A step swapped mid-session logs one row per exercise, so the rounds done before the swap
    // keep the exercise and load they were done with.
    const key = `${slot.step.id}|${slot.step.exercise.key}`;
    const prev = steps.get(key);
    // An exercise counted in metres, seconds or calories has no load: its unit is the measure.
    const target = measureOf(slot.step.exercise.unit) ? undefined : effectiveTarget(s, idx);
    const incline = effectiveIncline(s, idx);
    const reps = a.reps !== undefined ? a.reps : slot.step.forMode === 'reps' ? slot.step.forValue : undefined;
    const at = doneAtSec(s, a);
    const type = typeAt(s, idx);
    const amounts = Object.fromEntries(amountFields(slot).flatMap(f => {
      const v = amountAt(s, slot, f);
      return v === undefined ? [] : [[f, v]];
    }));
    const set: SetResult = { ...(reps !== undefined ? { reps } : {}), ...(target !== undefined ? { load: target } : {}), ...(at !== undefined ? { at } : {}), ...(type !== 'normal' ? { type } : {}), ...(a.seconds !== undefined ? { seconds: a.seconds } : {}), ...amounts };
    // `target` and `reps` are for readers from before per-set rows: a warm-up is not the load
    // worked at and its reps are not work, so they stay out of both.
    const warm = type === 'warmup';
    // A working set short of its prescribed reps is a miss. A drop set is not: it inherits the
    // step's reps, and fewer at the lighter load is the point of it.
    const short = !warm && type !== 'drop' && reps !== undefined && slot.step.forMode === 'reps' && reps < slot.step.forValue;
    const success = ruled(slot) ? (prev?.success ?? true) && !short : undefined;
    steps.set(key, { stepId: slot.step.id, exerciseKey: slot.step.exercise.key, target: warm ? (prev?.target ?? target) : target, ...(incline !== undefined ? { incline } : {}), reps: [...(prev?.reps ?? []), ...(reps !== undefined && !warm ? [reps] : [])], ...(success !== undefined ? { success } : {}), sets: [...(prev?.sets ?? []), set] });
  }
  // A set of the step left undone (skipped, never reached) is a missed session for the progression
  // rules, not a success. An AMRAP's rounds are a guess, so its undone ones say nothing, and a
  // planned drop set left out is not a working set missed.
  for (const [idx, slot] of s.slots.entries()) {
    if (slot.kind !== 'work' || slot.step.kind !== 'exercise' || slot.mode === 'amrap' || s.actuals[slot.id]?.doneAt || typeAt(s, idx) === 'warmup' || typeAt(s, idx) === 'drop') continue;
    const row = steps.get(`${slot.step.id}|${slot.step.exercise.key}`);
    if (row && row.success !== undefined) row.success = false;
  }
  // A lift dropped part-way: its slots left the session with the drop, but its sets were not done.
  for (const row of steps.values()) if (row.success !== undefined && s.dropped.includes(row.stepId)) row.success = false;
  let score: number | undefined;
  if (type === 'time') score = timeScore(s, now) ?? durationSec;
  else if (type === 'rounds') {
    const amrap = r.items.find((i): i is Block => i.kind === 'block' && i.mode === 'amrap');
    if (amrap) {
      const done = s.blockDone[amrap.id] ?? 0;
      // A round is the exercises still in the session: one dropped at the start is not in any
      // round, and counting it made four rounds of the other two read as "2 rounds + 15 reps".
      const inRound = amrap.steps.filter(x => x.kind === 'exercise' && !s.dropped.includes(x.id));
      const per = inRound.length || 1;
      const rounds = Math.floor(done / per);
      const extraSlots = done - rounds * per;
      // Rounds ticked whole leave no part round in the slots: the reps into it were asked at the cap.
      const extraReps = inRound.slice(0, extraSlots).reduce((t, x) => t + (x.kind === 'exercise' && x.forMode === 'reps' ? x.forValue : 0), 0) + (s.extraReps?.[amrap.id] ?? 0);
      score = rounds + Math.min(999, extraReps) / 1000;
    }
  } else if (type === 'reps') score = [...steps.values()].reduce((t, x) => t + (x.reps?.reduce((a, b) => a + b, 0) ?? 0), 0);
  const split = splits(s);
  // A main block for time whose cap ran out, or any main block ended early, did not finish: the
  // session is not a completed one, and a capped for-time scores the reps it reached at the cap.
  const blockOf = (id: string) => r.items.find((i): i is Block => i.kind === 'block' && i.id === id);
  const main = (id: string) => (blockOf(id)?.role ?? 'main') === 'main';
  const capped = (s.capped ?? []).filter(id => main(id) && (blockOf(id)?.mode === 'fortime' || blockOf(id)?.mode === 'ladder'));
  const cut = capped.length > 0 || (s.endedEarly ?? []).some(main);
  const cap = type === 'time' && capped.length ? { capped: true, capReps: capReps(s, capped), scoreText: '' } : undefined;
  if (cap) cap.scoreText = `Capped · ${cap.capReps} ${cap.capReps === 1 ? 'rep' : 'reps'}`;
  return { runsheetId: s.runsheetId, startedAt: new Date(s.startedAt).toISOString(), endedAt: new Date(s.endedAt ?? now).toISOString(), score, ...(cap ?? {}), steps: [...steps.values()], ...(split.length ? { splits: split } : {}), notes: undefined, durationSec, completed: s.phase === 'done' && s.i >= s.slots.length && !cut, title: r.title };
};

/** Reps done in the given blocks: what a capped for-time scores. A set of reps counts what was
 * counted, else the plan; other work (metres, a hold) has no reps to add. */
const capReps = (s: RunState, blocks: string[]): number =>
  s.slots.reduce((t, sl) => {
    const a = s.actuals[sl.id];
    if (sl.kind !== 'work' || sl.step.kind !== 'exercise' || !sl.blockId || !blocks.includes(sl.blockId) || a?.doneAt === undefined || typeAt(s, s.slots.indexOf(sl)) === 'warmup') return t;
    return t + (a.reps ?? (sl.step.forMode === 'reps' ? sl.step.forValue : 0));
  }, 0);

/** Seconds spent in the main parts — blocks and loose steps that are not a warm-up or cool-down —
 * each from its start to when it was left: the lead-in and the time parked at a Start block gate
 * fall between parts, and pauses are out of the session clock already. Undefined when no main part
 * has started. */
const timeScore = (s: RunState, now: number): number | undefined => {
  const end = elapsed(s, now);
  let total: number | undefined;
  for (const [p, at] of Object.entries(s.partAt ?? {})) {
    const role = s.slots.find(sl => sl.part === Number(p))?.role ?? 'main';
    if (role !== 'main') continue;
    total = (total ?? 0) + Math.max(0, (s.partOut?.[Number(p)] ?? end) - at);
  }
  return total === undefined ? undefined : Math.round(total);
};

/** Session time a slot was done at. A run saved before `at` was kept falls back to its clock time
 * less every pause, which is right unless the pause came after it. */
const doneAtSec = (s: RunState, a: Actual | undefined): number | undefined => {
  if (a?.doneAt === undefined) return undefined;
  return a.at ?? Math.max(0, Math.round((a.doneAt - s.startedAt - s.pausedMs) / 1000));
};

/**
 * When each round of a circuit or AMRAP finished: the latest tick in the round. A block of one
 * exercise done for sets is left out — its set times are on the sets. A round counts once it is
 * closed (its last exercise done, or a later round begun); the first round that is not ends the
 * list, so an AMRAP's half round at the cap is not a split.
 */
export const splits = (s: RunState): RoundSplit[] => {
  const blocks = new Map<string, Map<number, Slot[]>>();
  for (const sl of s.slots) {
    if (sl.kind !== 'work' || !sl.blockId) continue;
    const rounds = blocks.get(sl.blockId) ?? new Map<number, Slot[]>();
    rounds.set(sl.round, [...(rounds.get(sl.round) ?? []), sl]);
    blocks.set(sl.blockId, rounds);
  }
  const out: RoundSplit[] = [];
  for (const [blockId, rounds] of blocks) {
    const all = [...rounds.values()].flat();
    const circuit = all.some(sl => sl.mode === 'amrap' || sl.mode === 'fortime') || [...rounds.values()].some(r => r.length > 1);
    if (!circuit) continue;
    const at: number[] = [];
    const starts: number[] = [];
    const order = [...rounds.keys()].sort((a, b) => a - b);
    for (const [k, r] of order.entries()) {
      const round = rounds.get(r)!;
      const times = round.map(sl => doneAtSec(s, s.actuals[sl.id])).filter((t): t is number => t !== undefined);
      const later = order.slice(k + 1).some(r => rounds.get(r)!.some(sl => s.actuals[sl.id]?.doneAt !== undefined));
      const closed = s.actuals[round[round.length - 1].id]?.doneAt !== undefined || later;
      if (!times.length || !closed) break;
      at.push(Math.max(...times));
      const began = s.roundAt?.[blockId]?.[r];
      if (began !== undefined) starts.push(Math.round(began));
    }
    const from = s.partAt?.[[...rounds.values()][0][0].part];
    if (at.length) out.push({ blockId, at, ...(from !== undefined ? { from: Math.round(from) } : {}), ...(starts.length === at.length ? { starts } : {}) });
  }
  return out;
};

// ── persistence ──
const KEY = 'tiger:run';
/** Keep the run on the device. `sheet` is the workout as this session runs it when that is not the
 * saved workout (a "Just this time" change, a version run again): the page holding it is gone
 * after a reload, and the resumed session is still logged with its version. Sets added mid-session
 * are slots, so they are in the run itself. */
export const persist = (s: RunState, sheet?: Runsheet) => {
  try {
    localStorage.setItem(KEY, JSON.stringify({ ...s, savedAt: Date.now(), ...(sheet ? { sheet } : {}) }));
    keptWrite(undefined);
  } catch (e) {
    // The storage is full or cannot be written: said, and this same copy tried again until a
    // newer one, or a clear, replaces it.
    keptWrite(e, () => persist(s, sheet));
  }
};
export const clearPersisted = () => {
  try {
    localStorage.removeItem(KEY);
  } catch {
    /* ignore */
  }
  keptWrite(undefined);
};
/** Told the outcome of every write of the kept run: `error` undefined once it is on the device or
 * cleared, else what stopped it and how to try again. The app hands it to its storage notice. */
let keptWrite: (error: unknown, retry?: () => void) => void = () => {};
export const onKeptWrite = (report: typeof keptWrite) => {
  keptWrite = report;
};
/** Where a kept run that cannot be read is set aside, so it can still be looked at. */
export const UNREADABLE_KEY = 'tiger:run-unreadable';
const isObj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const num = (v: unknown) => typeof v === 'number' && Number.isFinite(v);
const PHASES: readonly unknown[] = ['ready', 'lead', 'running', 'paused', 'done'];
/** What the timer and home read from a kept run without checking: a run without it would crash them. */
const readable = (r: unknown): boolean =>
  isObj(r) &&
  typeof r.runsheetId === 'string' &&
  typeof r.title === 'string' &&
  PHASES.includes(r.phase) &&
  Array.isArray(r.slots) &&
  r.slots.length > 0 &&
  r.slots.every(sl => isObj(sl) && typeof sl.id === 'string' && (sl.kind === 'work' || sl.kind === 'rest') && isObj(sl.step)) &&
  Number.isInteger(r.i) &&
  (r.i as number) >= 0 &&
  (r.i as number) <= r.slots.length &&
  [r.startedAt, r.slotStartedAt, r.pausedMs, r.leadSec].every(num) &&
  (r.phase === 'done' || num(r.savedAt)) &&
  isObj(r.actuals) &&
  Object.values(r.actuals).every(isObj) &&
  Array.isArray(r.dropped) &&
  isObj(r.blockStart) &&
  isObj(r.blockDone) &&
  (r.sheet === undefined || (isObj(r.sheet) && Array.isArray(r.sheet.items)));
let unreadable = false;
/** True once a kept run could not be read and was set aside: home says the session could not be restored. */
export const keptUnreadable = () => unreadable;
export const dismissUnreadable = () => {
  unreadable = false;
};
/** A set of work was done: a rest run out says nothing. */
export const didWork = (s: RunState) => s.slots.some(sl => sl.kind === 'work' && s.actuals[sl.id]?.doneAt !== undefined);

const KEPT_MS = 6 * 3600 * 1000;
export type Kept = { state: RunState; savedAt: number; /** See `persist`. */ sheet?: Runsheet };

/** The run kept on this device, if it is not done and under six hours old — or older with work done,
 * which can still be saved — and, given a workout id, only if it is that workout's. */
export const loadPersisted = (runsheetId?: string): Kept | null => {
  let raw: string | null;
  try {
    raw = localStorage.getItem(KEY);
  } catch {
    return null;
  }
  if (raw === null) return null;
  let r;
  try {
    r = JSON.parse(raw);
  } catch {
    r = undefined;
  }
  if (!readable(r)) {
    // Moved out of the way, not deleted: the timer and home load, and the copy can still be looked at.
    console.error('[tiger] the session kept on this device could not be read; kept under', UNREADABLE_KEY);
    try {
      localStorage.setItem(UNREADABLE_KEY, raw);
    } catch {
      /* no room for a second copy */
    }
    clearPersisted();
    unreadable = true;
    return null;
  }
  try {
    if (r.phase === 'done') return null;
    const { savedAt, sheet, ...state } = r;
    if (!(Date.now() - savedAt < KEPT_MS) && !didWork(state as RunState)) return null;
    if (runsheetId !== undefined && r.runsheetId !== runsheetId) return null;
    return { state: state as RunState, savedAt, ...(sheet ? { sheet: sheet as Runsheet } : {}) };
  } catch {
    return null;
  }
};
/** A kept run, picked up again: paused at the moment it was last saved, so the time the tab was
 * closed never counts and nothing counts down before you are ready (as on iOS). */
export const restore = (s: RunState, savedAt: number, now = Date.now()): RunState => {
  if (s.phase === 'running' || s.phase === 'lead') return pause(s, savedAt);
  // Parked at a gate: the clock runs there, so the time the tab was closed comes out as a pause.
  if (s.phase === 'ready' && now > savedAt) return { ...s, pausedMs: s.pausedMs + (now - savedAt), slotStartedAt: s.slotStartedAt + (now - savedAt) };
  return s;
};

/** What Start asks about a kept run. Its own workout's can be resumed while under six hours old;
 * any with a set done can be saved as it stands. Another workout's run with nothing done is not
 * worth a question: starting writes over it. */
export interface KeptAsk {
  kept: Kept;
  own: boolean;
  canResume: boolean;
  canSave: boolean;
}
export const keptAsk = (kept: Kept | null, runsheetId: string, now: number): KeptAsk | null => {
  if (!kept) return null;
  const own = kept.state.runsheetId === runsheetId;
  const canResume = own && now - kept.savedAt < KEPT_MS;
  const canSave = didWork(kept.state);
  return canResume || canSave ? { kept, own, canResume, canSave } : null;
};

/** A kept run logged as it stands, without resuming: timed to its last save, not to now. `r` is
 * its workout, or a stand-in with its id and title when the workout is gone. */
export const keptResult = (kept: Kept, r: Runsheet): SessionResult => {
  const done = finish(restore(kept.state, kept.savedAt, kept.savedAt), kept.savedAt);
  return { ...toResult(done, r, kept.savedAt), id: sessionId(done) };
};
