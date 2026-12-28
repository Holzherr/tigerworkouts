import { describe, expect, it } from 'vitest';
import type { SessionResult } from '@/features/runsheet/progression';
import { celebrate, deltaLines, effortWord, streakLabel, totalVolume } from './celebrate';
import { sessionPRs } from './logbook';

const s = (id: string, startedAt: string, steps: SessionResult['steps'], extra: Partial<SessionResult> = {}): SessionResult => ({ id, runsheetId: 'push', title: 'Push', startedAt, steps, ...extra });
const bench = (...sets: [number, number][]) => ({ stepId: 'b', exerciseKey: 'bench', sets: sets.map(([load, reps]) => ({ load, reps })) });
const pushups = (...reps: number[]) => ({ stepId: 'p', exerciseKey: 'pushup', sets: reps.map(r => ({ reps: r })) });

const past = [
  s('s1', '2026-09-01T10:00:00Z', [bench([60, 8], [60, 8]), pushups(15)], { score: 600, durationSec: 1800 }),
  s('s2', '2026-09-08T10:00:00Z', [bench([62.5, 8], [62.5, 6]), pushups(18)], { score: 580, durationSec: 1700 }),
  s('other', '2026-09-10T10:00:00Z', [], { runsheetId: 'run', title: 'Run' }),
];
const today = s('s3', '2026-09-15T10:00:00Z', [bench([65, 5], [67.5, 3]), pushups(17)], { score: 560, durationSec: 1760 });

describe('sessionPRs', () => {
  it('lists one record per exercise, the best set that beat what stood before', () => {
    expect(sessionPRs(today, [...past, today])).toEqual([{ exerciseKey: 'bench', set: { load: 65, reps: 5 } }]);
  });
  it('is empty the first time an exercise is done', () => {
    expect(sessionPRs(past[0], past)).toEqual([]);
  });
  it('ignores sessions after this one, so an old session keeps its PRs', () => {
    const later = s('s4', '2026-09-20T10:00:00Z', [bench([80, 5])]);
    expect(sessionPRs(past[1], [...past, later]).map(p => p.exerciseKey)).toEqual(['bench', 'pushup']);
  });
  it('works whether or not the session is already in the list', () => {
    expect(sessionPRs(today, past)).toEqual(sessionPRs(today, [...past, today]));
  });
});

describe('celebrate', () => {
  it('counts every session logged before it, this one included', () => {
    expect(celebrate(today, [...past, today]).ordinal).toBe(4);
    expect(celebrate(today, past).ordinal).toBe(4);
    expect(celebrate(past[0], past).ordinal).toBe(1);
  });
  it('compares with the last time of the same workout only', () => {
    const c = celebrate(today, [...past, today]);
    expect(c.last?.id).toBe('s2');
    expect(c.deltas).toEqual({ score: -20, durationSec: 60, volume: 65 * 5 + 67.5 * 3 - (62.5 * 8 + 62.5 * 6) });
  });
  it('has no deltas the first time', () => {
    const c = celebrate(past[0], past);
    expect(c.last).toBeUndefined();
    expect(c.deltas).toEqual({});
  });
  it('carries the streak as of the session', () => {
    expect(celebrate(today, [...past, today]).streak).toMatchObject({ weeks: 3, thisWeek: 1, total: 4 });
  });
  it('sums volume across exercises and skips unloaded work', () => {
    expect(totalVolume(today)).toBe(65 * 5 + 67.5 * 3);
    expect(totalVolume(s('x', '2026-09-01T00:00:00Z', [pushups(20)]))).toBeUndefined();
  });
});

describe('deltaLines', () => {
  const c = celebrate(today, [...past, today]);
  it('a lower time is faster and better', () => {
    expect(deltaLines(c, 'time')[0]).toEqual({ label: 'Score', text: '0:20 faster', better: true });
  });
  it('a lower rep score is worse', () => {
    expect(deltaLines(c, 'reps')[0]).toEqual({ label: 'Score', text: '−20 reps', better: false });
  });
  it('volume, then the top load per lift; duration only when nothing else speaks', () => {
    expect(deltaLines(c, 'none', () => ({ name: 'Bench press', unit: 'kg' }))).toEqual([
      { label: 'Volume', text: '−348 kg', better: false },
      { label: 'Bench press', text: '67.5 kg · +5 kg', better: true },
    ]);
  });
  it('timed sets have no volume: the loads and the effort are what compare', () => {
    const timed = (key: string, ...loads: number[]) => ({ stepId: key, exerciseKey: key, sets: loads.map(load => ({ load, seconds: 30 })) });
    const a = s('a', '2026-09-01T10:00:00Z', [timed('press', 22.5, 22.5), timed('swing', 24), timed('sprint', 14.5)], { durationSec: 2520, rpe: 6 });
    const b = s('b', '2026-09-08T10:00:00Z', [timed('press', 25, 22.5), timed('swing', 24), timed('sprint', 14.5)], { durationSec: 2466, rpe: 7 });
    const units: Record<string, string> = { press: 'kg', swing: 'kg', sprint: 'kph' };
    const cc = celebrate(b, [a, b]);
    expect(cc.lifts).toEqual([
      { exerciseKey: 'press', top: 25, delta: 2.5 },
      { exerciseKey: 'swing', top: 24, delta: 0 },
      { exerciseKey: 'sprint', top: 14.5, delta: 0 },
    ]);
    expect(deltaLines(cc, 'none', key => ({ name: key, unit: units[key] }))).toEqual([
      { label: 'press', text: '25 kg · +2.5 kg', better: true },
      { label: 'swing', text: '24 kg · same' },
      { label: 'sprint', text: '14.5 kph · same' },
      { label: 'Effort', text: '7 / 10 · load 288 · was 252' },
    ]);
  });
  it('a first rating shows without a load to set it against', () => {
    const a = s('a', '2026-09-01T10:00:00Z', [], { durationSec: 1800 });
    const b = s('b', '2026-09-08T10:00:00Z', [], { durationSec: 1800, rpe: 8 });
    expect(deltaLines(celebrate(b, [a, b]), 'none')).toEqual([{ label: 'Effort', text: '8 / 10' }]);
  });
});

describe('an AMRAP against last time', () => {
  it('sets rounds and reps apart, never the encoded numbers', () => {
    const a = s('a', '2026-09-01T10:00:00Z', [], { runsheetId: 'cindy', score: 6.015 });
    const b = s('b', '2026-09-08T10:00:00Z', [], { runsheetId: 'cindy', score: 7.003 });
    expect(deltaLines(celebrate(b, [a, b]), 'rounds')[0]).toEqual({ label: 'Score', text: '+1 round − 12 reps', better: true });
    const c = s('c', '2026-09-15T10:00:00Z', [], { runsheetId: 'cindy', score: 7.01 });
    expect(deltaLines(celebrate(c, [a, b, c]), 'rounds')[0]).toEqual({ label: 'Score', text: '+7 reps', better: true });
  });
});

describe('a capped for-time', () => {
  it('is not set against a finish time', () => {
    const a = s('a', '2026-09-01T10:00:00Z', [], { runsheetId: 'fran', score: 420 });
    const b = s('b', '2026-09-08T10:00:00Z', [], { runsheetId: 'fran', score: 720, capped: true, capReps: 57, completed: false });
    expect(celebrate(b, [a, b]).deltas.score).toBeUndefined();
  });
});

describe('short sessions', () => {
  it('say seconds under a minute', () => {
    const a = s('a', '2026-09-01T10:00:00Z', [], { durationSec: 37 });
    const b = s('b', '2026-09-02T10:00:00Z', [], { durationSec: 6 });
    expect(deltaLines(celebrate(b, [a, b]), 'none')).toEqual([{ label: 'Time', text: '31s shorter' }]);
  });
});

describe('labels', () => {
  it('words the effort scale the way Health does', () => {
    expect([1, 3, 4, 6, 7, 8, 9, 10].map(effortWord)).toEqual(['Easy', 'Easy', 'Moderate', 'Moderate', 'Hard', 'Hard', 'All out', 'All out']);
  });
  it('leaves out a one-week streak', () => {
    expect(streakLabel({ weeks: 1, thisWeek: 2, lastWeek: 0, total: 5 })).toBe('2 this week');
    expect(streakLabel({ weeks: 3, thisWeek: 1, lastWeek: 2, total: 9 })).toBe('3 weeks running · 1 this week');
  });
});
