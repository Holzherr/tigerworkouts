/**
 * What the finish screen leads with: which workout this was in the count, the streak, the records
 * set today and how it compares with the last time the same workout was done. Pure functions over
 * `SessionResult[]`; ported one for one to `ios/TigerWorkouts/Results/Celebrate.swift`.
 */
import { fmtClock } from '@/shared/utils/ui-utils';
import { fmtInUnit, fmtMass, loadDelta } from '@/shared/utils/units';
import { wallDate } from '@/shared/utils/dates';
import type { Runsheet, ScoreType } from '@/features/runsheet/model';
import { fmtScore, isWorking, type SessionResult } from '@/features/runsheet/progression';
import { streak, type Streak } from './effort';
import { roundPRs, type RoundPR } from './rounds';
import { sessionPRs, sessionVolume, setsOf, type SessionPR } from './logbook';

export interface Celebration {
  /** 42 for the 42nd session ever logged, this one included. */
  ordinal: number;
  streak: Streak;
  prs: SessionPR[];
  /** A round faster than any before it in this workout, per block. */
  rounds: RoundPR[];
  /** Load × reps over the whole session. Undefined when nothing was both loaded and counted. */
  volume?: number;
  /** The previous session of the same workout, if there is one. */
  last?: SessionResult;
  /** This session minus the last one, per number both have. */
  deltas: { score?: number; durationSec?: number; volume?: number };
  /** The top load per exercise against last time, changed ones first, three at most. */
  lifts?: LiftDelta[];
  /** The session's effort rating, once it has one. */
  effort?: Effort;
}

/** One exercise's heaviest (or fastest) working set against the last time of the same workout. */
export interface LiftDelta {
  exerciseKey: string;
  /** Today's top load, in the exercise's stored unit. */
  top: number;
  /** Today's top minus last time's. */
  delta: number;
}

/** Session RPE (Foster): the 1–10 rating, and rating × minutes as the session's load. */
export interface Effort {
  rpe: number;
  load?: number;
  lastLoad?: number;
}

/** The heaviest working load per exercise, in the order first done. A measure logged as a load
 * (metres, seconds, calories) is not one. */
export const topLoads = (r: SessionResult, unitOf: (key: string) => string | undefined = () => undefined): { key: string; top: number }[] => {
  const out: { key: string; top: number }[] = [];
  for (const s of r.steps) {
    const loads = setsOf(s, unitOf(s.exerciseKey)).filter(isWorking).map(x => x.load).filter((n): n is number => n !== undefined && n > 0);
    if (!loads.length) continue;
    const top = Math.max(...loads);
    const had = out.find(o => o.key === s.exerciseKey);
    if (had) had.top = Math.max(had.top, top);
    else out.push({ key: s.exerciseKey, top });
  }
  return out;
};

/** Rating × minutes, whole: Foster's session load. */
export const sessionLoad = (r: SessionResult): number | undefined => (r.rpe && r.durationSec && r.durationSec > 0 ? Math.round((r.rpe * r.durationSec) / 60) : undefined);

const same = (a: SessionResult, b: SessionResult) => (a.id && b.id ? a.id === b.id : a.runsheetId === b.runsheetId && a.startedAt === b.startedAt);

/** Load × reps across every exercise in the session. */
export const totalVolume = (r: SessionResult, unitOf: (key: string) => string | undefined = () => undefined): number | undefined => {
  const vs = r.steps.map(s => sessionVolume({ sets: setsOf(s, unitOf(s.exerciseKey)) })).filter((n): n is number => n !== undefined);
  return vs.length ? vs.reduce((a, b) => a + b, 0) : undefined;
};

/** `all` is every session logged, with or without this one in it. `unitOf` gives an exercise's
 * unit, for rows that logged metres, seconds or calories as a load. `runsheet`, the workout it ran,
 * keeps the blocks whose round time the timer fixed out of the round records. */
export const celebrate = (result: SessionResult, all: SessionResult[], today = wallDate(result), unitOf: (key: string) => string | undefined = () => undefined, runsheet?: Runsheet): Celebration => {
  const others = all.filter(r => !same(r, result));
  const before = others.filter(r => r.startedAt < result.startedAt);
  const last = result.activity ? undefined : before.filter(r => r.runsheetId === result.runsheetId && !r.activity).sort((a, b) => b.startedAt.localeCompare(a.startedAt))[0];
  const volume = totalVolume(result, unitOf);
  const lastVolume = last && totalVolume(last, unitOf);
  const diff = (a?: number, b?: number) => (a !== undefined && b !== undefined ? a - b : undefined);
  const deltas: Celebration['deltas'] = {};
  // A capped for-time scored the cap, not a finish time: nothing to set against a finish.
  const score = result.capped || last?.capped ? undefined : diff(result.score, last?.score);
  const durationSec = diff(result.durationSec, last?.durationSec);
  const vol = diff(volume, lastVolume);
  if (score !== undefined) deltas.score = score;
  if (durationSec !== undefined) deltas.durationSec = durationSec;
  if (vol !== undefined) deltas.volume = vol;
  const was = new Map((last ? topLoads(last, unitOf) : []).map(o => [o.key, o.top]));
  const both = topLoads(result, unitOf).flatMap(now => (was.has(now.key) ? [{ exerciseKey: now.key, top: now.top, delta: now.top - was.get(now.key)! }] : []));
  const lifts = [...both.filter(l => l.delta !== 0), ...both.filter(l => l.delta === 0)].slice(0, 3);
  const load = sessionLoad(result);
  const lastLoad = last && sessionLoad(last);
  const effort: Effort | undefined = result.rpe ? { rpe: result.rpe, ...(load !== undefined ? { load } : {}), ...(lastLoad !== undefined ? { lastLoad } : {}) } : undefined;
  return {
    ordinal: before.length + 1,
    streak: streak([...others.filter(r => r.startedAt <= result.startedAt), result], today),
    prs: sessionPRs(result, all, unitOf),
    rounds: roundPRs(result, all, runsheet),
    ...(volume !== undefined ? { volume } : {}),
    ...(last ? { last } : {}),
    deltas,
    ...(lifts.length ? { lifts } : {}),
    ...(effort ? { effort } : {}),
  };
};

export interface DeltaLine {
  label: string;
  text: string;
  /** True when this is the better direction, false when worse, undefined when neither (duration, a tie). */
  better?: boolean;
}

/** "850 kg", "1.2 t", "2,646 lb": volume in the unit loads show in (U11). */
const kg = (n: number) => fmtMass(n);

/**
 * The comparison lines under "vs last time". Time scores are better when lower; every other score,
 * volume and a lift's top load when higher. Duration only says longer or shorter, and only when
 * nothing else has anything to say. `exercise` gives an exercise's name and unit, by key.
 */
export const deltaLines = (c: Celebration, type: ScoreType, exercise: (key: string) => { name: string; unit?: string } = key => ({ name: key })): DeltaLine[] => {
  const out: DeltaLine[] = [];
  const { score, durationSec, volume } = c.deltas;
  if (score !== undefined && type !== 'none') {
    if (score === 0) out.push({ label: 'Score', text: 'Same as last time' });
    else if (type === 'time') out.push({ label: 'Score', text: `${fmtClock(Math.abs(score))} ${score < 0 ? 'faster' : 'slower'}`, better: score < 0 });
    else if (type === 'rounds' && c.last?.score !== undefined) out.push(roundsDelta(c.last.score + score, c.last.score));
    else out.push({ label: 'Score', text: `${score > 0 ? '+' : '−'}${fmtScore(type, Math.round(Math.abs(score) * 1000) / 1000)}`, better: score > 0 });
  }
  if (volume !== undefined) {
    out.push(volume === 0 ? { label: 'Volume', text: 'Same as last time' } : { label: 'Volume', text: `${volume > 0 ? '+' : '−'}${kg(volume)}`, better: volume > 0 });
  }
  for (const l of c.lifts ?? []) {
    const { name, unit } = exercise(l.exerciseKey);
    const u = unit?.replace(' per arm', '');
    out.push(l.delta === 0 ? { label: name, text: `${fmtInUnit(l.top, u)} · same` } : { label: name, text: `${fmtInUnit(l.top, u)} · ${loadDelta(l.delta, u)}`, better: l.delta > 0 });
  }
  if (c.effort) {
    const { rpe, load, lastLoad } = c.effort;
    out.push({ label: 'Effort', text: `${rpe} / 10${load !== undefined && lastLoad !== undefined ? ` · load ${load} · was ${lastLoad}` : ''}` });
  }
  if (!out.length && durationSec !== undefined && Math.abs(durationSec) >= 30) {
    const a = Math.abs(durationSec);
    out.push({ label: 'Time', text: `${a < 60 ? `${Math.round(a)}s` : `${Math.round(a / 60)} min`} ${durationSec > 0 ? 'longer' : 'shorter'}` });
  }
  return out;
};

/** An AMRAP score is rounds + reps / 1000, so the two are set against each other apart: 7 + 3 on
 * 6 + 15 is "+1 round − 12 reps", never a subtraction of the encoded numbers. A partial round is
 * always fewer reps than a round, so more rounds is better whatever the reps. */
const roundsDelta = (now: number, was: number): DeltaLine => {
  const split = (x: number) => [Math.floor(x + 1e-9), Math.round((x - Math.floor(x + 1e-9)) * 1000)];
  const [r1, p1] = split(now);
  const [r0, p0] = split(was);
  const dr = r1 - r0;
  const dp = p1 - p0;
  const part = (n: number, one: string, many: string) => `${Math.abs(n)} ${Math.abs(n) === 1 ? one : many}`;
  const parts = [dr ? `${dr > 0 ? '+' : '−'}${part(dr, 'round', 'rounds')}` : '', dp ? `${dr ? (dp > 0 ? '+ ' : '− ') : dp > 0 ? '+' : '−'}${part(dp, 'rep', 'reps')}` : ''].filter(Boolean);
  return { label: 'Score', text: parts.length ? parts.join(' ') : 'Same as last time', ...(parts.length ? { better: dr > 0 || (dr === 0 && dp > 0) } : {}) };
};

/** "Workout 42", "Workout 1". */
export const ordinalLabel = (n: number) => `Workout ${n}`;

/** "3 weeks running · 2 this week", or just "2 this week" before a streak exists. */
export const streakLabel = (s: Streak) => [s.weeks > 1 ? `${s.weeks} weeks running` : '', `${s.thisWeek} this week`].filter(Boolean).join(' · ');

/** "Heavy" words for the 1–10 effort scale, as Apple Health groups it. */
export const effortWord = (rpe: number) => (rpe <= 3 ? 'Easy' : rpe <= 6 ? 'Moderate' : rpe <= 8 ? 'Hard' : 'All out');

export { kg as fmtKg };
