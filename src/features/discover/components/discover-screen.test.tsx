import { fireEvent, render, screen, within } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { EX, priyanka } from '@/features/runsheet/fixtures';
import { makeExercise, type Runsheet } from '@/features/runsheet/model';
import type { SessionResult } from '@/features/runsheet/progression';
import { recommend } from '../recommend';
import { DiscoverScreen } from './discover-screen';

const fran: Runsheet = { id: 'cf-girls-fran', title: 'Fran', creator: 'CrossFit', source: { title: 'Fran', author: 'CrossFit', kind: 'benchmark' }, items: [] };
const ALL = [priyanka(), fran];
/** Four creators, no exercise in common: one session of Priyanka's circuit gives the ranking nothing to go on. */
const FEW: Runsheet[] = [
  ...ALL,
  { id: 'vid-burpees', title: 'Burpee blast', source: { title: 'Burpee blast', author: 'Sam Fixture', kind: 'video' }, items: [makeExercise(EX.bw_burpee, { forMode: 'minutes', forValue: 8 })] },
  { id: 'prog-lift-day-1', title: 'Day 1', program: { name: 'Lift', day: 'Day 1', order: 1 }, source: { title: 'Lift', author: 'Fixture Barbell Club', kind: 'program' }, items: [makeExercise(EX.bb_back_squat, { forMode: 'reps', forValue: 5 })] },
];
const ONE_SESSION: SessionResult[] = [{ runsheetId: priyanka().id!, startedAt: '2026-09-25T18:00:00Z', steps: [] }];
const OWN = [priyanka().id!];

describe('DiscoverScreen header', () => {
  it('has the Workouts title, a round New workout, a search field and Mine | Discover, Mine on', () => {
    const onCreate = vi.fn();
    render(<DiscoverScreen workouts={ALL} onOpen={() => {}} onCreate={onCreate} />);
    expect(screen.getByRole('heading', { name: 'Workouts' })).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'New workout' }));
    expect(onCreate).toHaveBeenCalled();
    expect(screen.getByPlaceholderText('Search')).toBeInTheDocument();
    expect(screen.getByRole('tab', { name: 'Mine' })).toHaveAttribute('aria-selected', 'true');
    expect(screen.getByRole('tab', { name: 'Discover' })).toHaveAttribute('aria-selected', 'false');
    expect(screen.queryByText('For you')).not.toBeInTheDocument();
  });
});

describe('DiscoverScreen Mine', () => {
  it('lists your own and saved workouts with a meta line and a play that starts straight away', () => {
    const onStart = vi.fn();
    const onOpen = vi.fn();
    render(<DiscoverScreen workouts={ALL} ownIds={OWN} savedIds={['cf-girls-fran']} results={ONE_SESSION} onOpen={onOpen} onStart={onStart} />);
    expect(screen.getByText(/· last done/)).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Start Fran' }));
    expect(onStart).toHaveBeenCalledWith(expect.objectContaining({ id: 'cf-girls-fran' }), 'saved');
    fireEvent.click(screen.getByText('Fran'));
    expect(onOpen).toHaveBeenCalledWith(expect.objectContaining({ id: 'cf-girls-fran' }), 'saved');
  });
  it('shows a coach row from the AI coach by its name, with the coach note as the why line', () => {
    const w: Runsheet = { id: 'u-ai', title: 'Heavier legs', creator: 'Coach Claude', description: 'Squats and lunges.', items: [] };
    render(<DiscoverScreen workouts={[w]} ownIds={['u-ai']} fromCoach={[{ id: 'a-ai', runsheet: w, coachName: 'Coach Claude', note: 'Squat up 2.5 kg.', done: false }]} onOpen={() => {}} />);
    expect(screen.getAllByText('Heavier legs')).toHaveLength(1);
    expect(screen.getByText('New · made for you')).toBeInTheDocument();
    expect(screen.getByText('Squat up 2.5 kg.')).toBeInTheDocument();
    expect(screen.getByText(/from Coach Claude/)).toBeInTheDocument();
  });
  it('pins a new workout made for you on top as Up next, with its why, and clears the badge once done', () => {
    // Made after the last session, and on top: not done yet, nothing else started since.
    const fresh: Runsheet = { id: 'u-fresh', title: 'Fresh one', creator: 'AI Coach', description: 'Balances the swings day. Same rhythm.', createdAt: '2026-09-26T09:00:00Z', source: { title: 'Fresh one', author: 'AI Coach', kind: 'user' }, items: [] };
    const { rerender, container } = render(<DiscoverScreen workouts={[priyanka(), fresh]} ownIds={[...OWN, 'u-fresh']} results={ONE_SESSION} onOpen={() => {}} />);
    const fresh_ = screen.getByText('Fresh one');
    const done = screen.getByText(priyanka().title);
    expect(fresh_.compareDocumentPosition(done) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(screen.getByText('New · made for you')).toBeInTheDocument();
    expect(screen.getByText('Balances the swings day.')).toBeInTheDocument();
    expect(container.querySelectorAll('[data-up-next]')).toHaveLength(1);
    expect(within(container.querySelector('[data-up-next]') as HTMLElement).getByText('Fresh one')).toBeInTheDocument();
    // Done once: no badge, and Up next moves to the one done longest ago.
    rerender(<DiscoverScreen workouts={[priyanka(), fresh]} ownIds={[...OWN, 'u-fresh']} results={[{ runsheetId: 'u-fresh', startedAt: '2026-10-01T18:00:00Z', steps: [] }, ...ONE_SESSION]} onOpen={() => {}} />);
    expect(screen.queryByText('New · made for you')).not.toBeInTheDocument();
    expect(within(container.querySelector('[data-up-next]') as HTMLElement).getByText(priyanka().title)).toBeInTheDocument();
  });
  it('puts Up next first with every workout done, above what a coach sent, and starts it as up_next', () => {
    const onStart = vi.fn();
    const own = ['u-a', 'u-b', 'u-c', 'u-d'];
    const results = own.map((runsheetId, i): SessionResult => ({ runsheetId, startedAt: `2026-10-${[22, 24, 25, 26][i]}T10:00:00Z`, steps: [] }));
    const { container } = render(<DiscoverScreen workouts={[...own.map((id): Runsheet => ({ id, title: id, items: [] })), fran]} ownIds={own} results={results} fromCoach={[{ id: 'a1', runsheet: fran, coachName: 'Sam', done: true }]} onOpen={() => {}} onStart={onStart} />);
    const starts = screen.getAllByRole('button', { name: /^Start / }).map(b => b.getAttribute('aria-label'));
    expect(starts).toEqual(['Start u-a', 'Start Fran', 'Start u-d', 'Start u-c', 'Start u-b']);
    expect(container.querySelector('[data-up-next]')).toBe(container.querySelector('.space-y-2 > div'));
    fireEvent.click(screen.getByRole('button', { name: 'Start u-a' }));
    expect(onStart).toHaveBeenLastCalledWith(expect.objectContaining({ id: 'u-a' }), 'up_next');
    fireEvent.click(screen.getByRole('button', { name: 'Start u-d' }));
    expect(onStart).toHaveBeenLastCalledWith(expect.objectContaining({ id: 'u-d' }), 'mine');
  });
  it('makes the workout started most the Up next card, as your usual, with how many of the last five', () => {
    const own = ['u-a', 'u-b'];
    const ago = (days: number) => new Date(Date.now() - days * 86_400_000).toISOString();
    const results = [2, 4, 6, 9].map((d): SessionResult => ({ runsheetId: 'u-a', startedAt: ago(d), steps: [] })).concat([{ runsheetId: 'u-b', startedAt: ago(20), steps: [] }]);
    const { container } = render(<DiscoverScreen workouts={own.map((id): Runsheet => ({ id, title: id, items: [] }))} ownIds={own} results={results} onOpen={() => {}} />);
    const card = within(container.querySelector('[data-up-next]') as HTMLElement);
    expect(card.getByText('u-a')).toBeInTheDocument();
    expect(card.getByText('Up next · your usual')).toBeInTheDocument();
    expect(card.getByText(/· 4 of your last 5$/)).toBeInTheDocument();
  });
  it('shows what is in each workout by block name', () => {
    render(<DiscoverScreen workouts={ALL} ownIds={OWN} results={ONE_SESSION} onOpen={() => {}} />);
    const blocks = priyanka().items.flatMap(i => (i.kind === 'block' ? [i.name] : []));
    expect(screen.getByText(new RegExp(`^${blocks[0].replace(/[+]/g, '\\+')} · `))).toBeInTheDocument();
  });
  it('lists what a coach sent first, once, marked from the coach', () => {
    const onStart = vi.fn();
    render(<DiscoverScreen workouts={ALL} ownIds={OWN} savedIds={['cf-girls-fran']} fromCoach={[{ id: 'a1', runsheet: fran, coachName: 'Sam', done: false }]} onOpen={() => {}} onStart={onStart} />);
    const rows = screen.getAllByRole('button', { name: /^Start / }).map(b => b.getAttribute('aria-label'));
    expect(rows).toEqual(['Start Fran', `Start ${priyanka().title}`]);
    expect(screen.getByText(/from Sam/)).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Start Fran' }));
    // What a coach sent and is not done is the Up next card, and records it (review D2).
    expect(onStart).toHaveBeenCalledWith(expect.objectContaining({ id: 'cf-girls-fran' }), 'up_next');
  });
  it('has no carousels, no Up next and no week line', () => {
    render(<DiscoverScreen workouts={FEW} ownIds={OWN} results={ONE_SESSION} onOpen={() => {}} />);
    expect(screen.queryByText(/this week/)).not.toBeInTheDocument();
    expect(screen.queryByText(/Your last workout/)).not.toBeInTheDocument();
  });
  it('sends an empty Mine to Discover', () => {
    render(<DiscoverScreen workouts={FEW} onOpen={() => {}} />);
    expect(screen.getByText('No workouts yet')).toBeInTheDocument();
    fireEvent.click(screen.getByText('Discover workouts'));
    expect(screen.getByRole('tab', { name: 'Discover' })).toHaveAttribute('aria-selected', 'true');
  });
});

describe('DiscoverScreen Discover', () => {
  it('shows the For you picks under their reason above the catalogue, until a chip is on', () => {
    const recs = recommend(FEW, ONE_SESSION, ['cf-girls-fran']);
    expect(recs.length).toBeGreaterThan(0);
    render(<DiscoverScreen workouts={FEW} results={ONE_SESSION} savedIds={['cf-girls-fran']} initialTab="discover" onOpen={() => {}} />);
    const section = screen.getByRole('region', { name: recs[0].reason });
    expect(within(section).getByText(recs[0].runsheet.title)).toBeInTheDocument();
    expect(screen.getByText(/Everything ·/)).toBeInTheDocument();
    fireEvent.click(screen.getByRole('button', { name: 'Benchmarks' }));
    expect(screen.queryByRole('region', { name: recs[0].reason })).not.toBeInTheDocument();
  });
  it('lists the catalogue alone when the ranking returns nothing', () => {
    expect(recommend(FEW, ONE_SESSION)).toEqual([]);
    render(<DiscoverScreen workouts={FEW} results={ONE_SESSION} initialTab="discover" onOpen={() => {}} />);
    expect(screen.queryByRole('region')).not.toBeInTheDocument();
    expect(screen.getByText('Burpee blast')).toBeInTheDocument();
  });
  it('names the list a row was tapped in', () => {
    const onOpen = vi.fn();
    render(<DiscoverScreen workouts={ALL} results={[]} initialTab="discover" onOpen={onOpen} />);
    const rec = recommend(ALL, [])[0];
    fireEvent.click(within(screen.getByRole('region', { name: rec.reason })).getByText(rec.runsheet.title));
    expect(onOpen).toHaveBeenCalledWith(expect.objectContaining({ id: rec.runsheet.id }), 'recommended');
  });
});

describe('DiscoverScreen search', () => {
  it('lists matches from everything and names search', () => {
    const onOpen = vi.fn();
    render(<DiscoverScreen workouts={ALL} onOpen={onOpen} />);
    fireEvent.change(screen.getByPlaceholderText('Search'), { target: { value: 'fran' } });
    expect(screen.queryByRole('tab')).not.toBeInTheDocument();
    fireEvent.click(screen.getByText('Fran'));
    expect(onOpen).toHaveBeenCalledWith(expect.objectContaining({ id: 'cf-girls-fran' }), 'search');
  });
});

describe('search finds credited creators (Nick, 7 Nov 2026)', () => {
  it('lists a creator by handle above the workouts and opens their page', async () => {
    const { adaptedReel } = await import('@/features/creators/fixtures');
    let key = '';
    render(<DiscoverScreen workouts={[adaptedReel()]} onOpen={() => {}} onOpenCreator={k => (key = k)} />);
    fireEvent.change(screen.getByLabelText('Search'), { target: { value: '@samfix' } });
    fireEvent.click(screen.getByRole('button', { name: /Sam Fixture.*@samfixture/ }));
    expect(key).toBe('samfixture');
    expect(screen.getByText(/Adapted from @samfixture/)).toBeTruthy();
  });
});
