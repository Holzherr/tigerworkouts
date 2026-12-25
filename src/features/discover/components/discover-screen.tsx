import { Bookmark, ChevronRight, Play, Plus, Search } from 'lucide-react';
import { useMemo, useState } from 'react';
import { Chip } from '@/shared/components/ui/chip';
import { EmptyState } from '@/shared/components/ui/empty-state';
import { cn } from '@/shared/utils/ui-utils';
import { runsheetMinutes, type Runsheet } from '@/features/runsheet/model';
import type { SessionResult } from '@/features/runsheet/progression';
import { adaptedLine, findCreators, isAdapted } from '@/features/creators/credited';
import { recommend } from '../recommend';
import { catalogueList, uniqueById, type DiscoverFilter } from '../catalogue';
import { contentsLine, lastDoneById, lastDoneOf, mineLine, mineList, newBadge, upNextFirst, whyLine } from '../mine';
import { pickUpNext, upNextBadge, usualLine } from '../next-up';

export type DiscoverTab = 'mine' | 'discover';
/** The list a workout was tapped in, recorded on the session it starts. */
export type DiscoverOrigin = 'mine' | 'saved' | 'recommended' | 'search' | 'coach' | 'up_next';
export type { DiscoverFilter };

const TABS: { id: DiscoverTab; label: string }[] = [
  { id: 'mine', label: 'Mine' },
  { id: 'discover', label: 'Discover' },
];
const FILTERS: { id: DiscoverFilter; label: string }[] = [
  { id: 'all', label: 'All' },
  { id: 'coach', label: 'Coaches' },
  { id: 'benchmark', label: 'Benchmarks' },
  { id: 'program', label: 'Programs' },
  { id: 'video', label: 'Videos' },
  { id: 'article', label: 'NHS' },
  { id: 'protocol', label: 'Protocols' },
];

/** A workout a coach sent, as Mine lists it. */
export interface FromCoachRow {
  id: string;
  runsheet: Runsheet;
  coachName: string;
  /** The coach's note with it; shown as the why line in place of the description's. */
  note?: string;
  done: boolean;
  /** Another workout was started since it was sent: it no longer holds Up next (`passedOver`). */
  passed?: boolean;
}

export interface DiscoverScreenProps {
  workouts: Runsheet[];
  /** The user's logged sessions, newest first; drives Mine's order and the For you picks. */
  results?: SessionResult[];
  /** Ids the user saved, for Mine. */
  savedIds?: string[];
  /** The catalogue is still on its way (it loads after first paint): saved workouts not in
   * `workouts` yet hold their rows on Mine, and Discover shows a quiet stand-in below what it has. */
  catalogueLoading?: boolean;
  /** Ids of the user's own workouts, for Mine. */
  ownIds?: string[];
  /** What a coach sent, listed first on Mine. */
  fromCoach?: FromCoachRow[];
  /** `from` is the list the row was in, so the session can record where it was started. */
  onOpen: (r: Runsheet, from: DiscoverOrigin) => void;
  /** Runs a Mine row now, skipping the workout page. */
  onStart?: (r: Runsheet, from: DiscoverOrigin) => void;
  onOpenProgram?: (name: string, days: Runsheet[]) => void;
  /** Start a new workout from scratch: the round + top right. */
  onCreate?: () => void;
  initialTab?: DiscoverTab;
  initialFilter?: DiscoverFilter;
  title?: string;
  /** Rendered at the top of the list: the Resume banner for a session left running. */
  above?: React.ReactNode;
  /** Opens a credited creator's page (`#/by/<key>`); with it, a search lists matching creators first. */
  onOpenCreator?: (key: string) => void;
}

const wid = (r: Runsheet) => r.id ?? r.title;
/** Consecutive picks with the same reason share one header. */
const groupRecs = (recs: ReturnType<typeof recommend>) => {
  const out: [string, ReturnType<typeof recommend>][] = [];
  for (const r of recs) {
    const last = out[out.length - 1];
    if (last && last[0] === r.reason) last[1].push(r);
    else out.push([r.reason, [r]]);
  }
  return out;
};
/** "20 min · CrossFit", "45 min · StrongLifts 5×5 · Workout A". */
const about = (r: Runsheet) => [`${runsheetMinutes(r)} min`, r.program ? `${r.program.name} · ${r.program.day}` : isAdapted(r) ? adaptedLine(r) : (r.source?.author ?? r.creator)].filter(Boolean).join(' · ');

/**
 * One workout as a card: name and one meta line open its page; with `onStart`, a round coral play
 * starts it. On Mine a card says more, a line each (Nick, 18 Oct 2026): a New badge until it is
 * first done, with the description's first sentence under the title; what is in it; then the
 * meta. `upNext` gives the one card to do next a light coral edge and an "Up next" label
 * ("Up next · your usual" for the one started most).
 */
/** Rows held for workouts that are on their way: a Mine row's height, no text, no motion to read. */
const PendingRows = ({ n, label }: { n: number; label: string }) =>
  n > 0 ? (
    <div role="status" aria-label={label} className="space-y-2">
      {Array.from({ length: n }, (_, i) => (
        <div key={i} className="h-[81px] rounded-card border border-line bg-surface px-4 py-3">
          <div className="h-4 w-1/2 rounded bg-line-soft" />
          <div className="mt-2.5 h-3 w-3/4 rounded bg-line-soft" />
          <div className="mt-2 h-3 w-1/4 rounded bg-line-soft" />
        </div>
      ))}
    </div>
  ) : null;

const Row = ({ runsheet: r, meta, coach, badge, why, contents, upNext, upNextLabel = 'Up next', onOpen, onStart }: { runsheet: Runsheet; meta: string; coach?: boolean; badge?: string; why?: string; contents?: string; upNext?: boolean; upNextLabel?: string; onOpen: () => void; onStart?: () => void }) => (
  <div className={cn('flex items-center gap-2 rounded-card border bg-surface pr-2', upNext ? 'border-brand-line' : 'border-line')} data-up-next={upNext || undefined}>
    <button type="button" onClick={onOpen} className="flex min-h-14 min-w-0 flex-1 items-center gap-2 py-2.5 pl-4 text-left">
      <span className="flex min-w-0 flex-1 flex-col">
        <span className="block truncate text-[15px] font-bold">{r.title}</span>
        {/* Drawn above the title, read after it: the card is named by its title. */}
        {(badge || upNext) && (
          <span className="order-first mb-0.5 flex items-center gap-1.5 text-[11px] font-bold">
            {upNext && <span className="text-brand-ink">{upNextLabel}</span>}
            {badge && <span className="rounded-full bg-brand-soft px-2 py-px text-brand-ink">{badge}</span>}
          </span>
        )}
        {why && <span className="block truncate text-[12px] text-body">{why}</span>}
        {contents && <span className="block truncate text-[12px] text-body">{contents}</span>}
        {meta && <span className={cn('block truncate text-[12px]', coach ? 'font-semibold text-brand-ink' : 'text-muted')}>{meta}</span>}
      </span>
      {!onStart && <ChevronRight className="size-4 shrink-0 text-faint" />}
    </button>
    {onStart && (
      <button type="button" onClick={onStart} aria-label={`Start ${r.title}`} className="grid size-11 shrink-0 place-items-center rounded-full bg-brand text-white active:bg-brand-hover">
        <Play className="size-5 translate-x-px fill-current" />
      </button>
    )}
  </div>
);

/**
 * Home, plain (Nick, 17 Oct 2026, after Priyanka found it too busy): large "Workouts" title with a
 * round + for New workout, a search field, then two pill tabs. Mine (default): what a coach sent,
 * then your own and saved workouts, last done or made first, each a card with a coral play.
 * Discover: kind chips, the For you picks under their reasons while no chip is on, then the
 * catalogue (programs collapsed to one row each). A search lists matches from everything.
 */
export const DiscoverScreen = ({ workouts: given, results = [], savedIds = [], catalogueLoading = false, ownIds = [], fromCoach = [], onOpen, onStart, onOpenProgram, onCreate, initialTab = 'mine', initialFilter = 'all', title = 'Workouts', above, onOpenCreator }: DiscoverScreenProps) => {
  const [tab, setTab] = useState<DiscoverTab>(initialTab);
  const [q, setQ] = useState('');
  const [filter, setFilter] = useState<DiscoverFilter>(initialFilter);
  const [limit, setLimit] = useState(60);
  const searching = !!q.trim();
  // An id met twice (a public copy of one already here) is one workout: one row, one key.
  const workouts = useMemo(() => uniqueById(given), [given]);

  const recs = useMemo(() => recommend(workouts, results, savedIds), [workouts, results, savedIds]);
  const last = useMemo(() => lastDoneById(results), [results]);
  // Not yet done first, as the From your coach section had them.
  const coachRows = useMemo(() => [...fromCoach].sort((a, b) => Number(a.done) - Number(b.done)), [fromCoach]);
  const mine = useMemo(() => mineList(workouts, ownIds, savedIds, results, coachRows.map(c => wid(c.runsheet))), [workouts, ownIds, savedIds, results, coachRows]);
  const own = useMemo(() => new Set(ownIds), [ownIds]);
  const pendingSaved = useMemo(() => {
    if (!catalogueLoading) return 0;
    const have = new Set(workouts.map(wid));
    return savedIds.filter(id => !have.has(id)).length;
  }, [catalogueLoading, workouts, savedIds]);
  // One card to do next: what a coach sent and is not done, else Mine's own pick.
  const pick = useMemo(() => pickUpNext(mine, ownIds, results), [mine, ownIds, results]);
  const upNext = coachRows.find(c => !c.done && !c.passed)?.id ?? pick?.id;
  // Mine's Up next leads, above what a coach sent (all done then).
  const ordered = upNextFirst(mine, r => wid(r) === upNext);
  const lead = ordered.length > 0 && wid(ordered[0]) === upNext ? 1 : 0;

  const { programs, singles } = useMemo(() => catalogueList(workouts, q, filter), [workouts, q, filter]);

  /** A Mine card; the Up next card, played or opened, records `up_next`, so its starts read apart from the rest; else `mine` for your own and `saved` for a saved one, as on iOS (`Home.origin`). */
  const mineRow = (r: Runsheet) => {
    const done = lastDoneOf(r, last);
    const fresh = !done && own.has(wid(r));
    const next = wid(r) === upNext;
    const origin = next ? 'up_next' : own.has(wid(r)) ? 'mine' : 'saved';
    return <Row key={wid(r)} runsheet={r} badge={fresh ? newBadge(r) : undefined} why={fresh ? whyLine(r) : undefined} contents={contentsLine(r)} upNext={next} upNextLabel={upNextBadge(pick)} meta={[mineLine(r, done), next ? usualLine(pick) : undefined].filter(Boolean).join(' · ')} onOpen={() => onOpen(r, origin)} onStart={onStart && (() => onStart(r, origin))} />;
  };

  const creators = useMemo(() => (onOpenCreator && searching ? findCreators(workouts, q) : []), [onOpenCreator, searching, workouts, q]);
  const shown = singles.slice(0, limit);
  const catalogue = (
    <>
      {creators.map(c => (
        <button key={c.key} type="button" onClick={() => onOpenCreator?.(c.key)} className="flex min-h-14 w-full items-center gap-2 rounded-card border border-line bg-surface py-2.5 pr-3 pl-4 text-left active:bg-line-soft">
          <span className="min-w-0 flex-1">
            <span className="block truncate text-[15px] font-bold">{c.name}</span>
            <span className="block truncate text-[12px] text-muted">
              Creator{c.handle ? ` · @${c.handle}` : ''} · {c.workouts.length} {c.workouts.length === 1 ? 'workout' : 'workouts'}
            </span>
          </span>
          <ChevronRight className="size-4 shrink-0 text-faint" />
        </button>
      ))}
      {!searching && (
        <div className="px-1 pt-1 text-[11px] font-bold tracking-widest text-muted uppercase">
          {filter === 'all' ? 'Everything' : FILTERS.find(f => f.id === filter)?.label} · {programs.size + singles.length}
        </div>
      )}
      {[...programs.entries()].map(([name, days]) => (
        <button key={name} type="button" onClick={() => onOpenProgram?.(name, days)} className="flex min-h-14 w-full items-center gap-2 rounded-card border border-line bg-surface py-2.5 pr-3 pl-4 text-left active:bg-line-soft">
          <span className="min-w-0 flex-1">
            <span className="block truncate text-[15px] font-bold">{name}</span>
            <span className="block truncate text-[12px] text-muted">
              Program · {days.length} {days.length === 1 ? 'session' : 'sessions'} · {days[0].source?.author ?? days[0].creator}
            </span>
          </span>
          <ChevronRight className="size-4 shrink-0 text-faint" />
        </button>
      ))}
      {shown.map(r => (
        <Row key={wid(r)} runsheet={r} meta={about(r)} onOpen={() => onOpen(r, 'search')} />
      ))}
      {singles.length > shown.length && (
        <button type="button" onClick={() => setLimit(l => l + 60)} className="w-full py-3 text-center text-[13px] font-bold text-brand-ink">
          Show more ({singles.length - shown.length} left)
        </button>
      )}
      {programs.size === 0 && singles.length === 0 && creators.length === 0 && !catalogueLoading && <EmptyState title={searching ? `Nothing matches “${q}”` : 'Nothing here yet'} body="Try a creator, a program name or an exercise." />}
    </>
  );

  return (
    <div className="flex h-full min-h-0 flex-col bg-canvas">
      <header className="safe-top shrink-0 bg-surface px-4 pt-3 pb-3">
        <div className="flex items-center justify-between gap-3">
          <h1 className="text-[30px] leading-tight font-extrabold">{title}</h1>
          {onCreate && (
            <button type="button" onClick={onCreate} aria-label="New workout" className="grid size-11 shrink-0 place-items-center rounded-full bg-brand-soft text-brand-ink active:bg-brand-line/40">
              <Plus className="size-5" strokeWidth={2.5} />
            </button>
          )}
        </div>
        <label className="mt-2 flex h-11 items-center gap-2 rounded-tile border border-line bg-canvas px-3">
          <Search className="size-4 shrink-0 text-faint" />
          <input type="search" value={q} onChange={e => setQ(e.target.value)} placeholder="Search" aria-label="Search" className="min-w-0 flex-1 bg-transparent text-[16px] outline-none placeholder:text-faint" />
        </label>
        {!searching && (
          <div role="tablist" aria-label="Lists" className="mt-3 flex gap-2">
            {TABS.map(t => (
              <Chip key={t.id} role="tab" aria-selected={tab === t.id} variant={tab === t.id ? 'on' : 'outline'} onClick={() => setTab(t.id)} className="h-11 px-5 text-[15px]">
                {t.label}
              </Chip>
            ))}
          </div>
        )}
      </header>

      <div className="min-h-0 flex-1 space-y-2 overflow-y-auto px-3 py-3">
        {above}
        {searching && catalogue}
        {searching && <PendingRows n={catalogueLoading ? 3 : 0} label="Loading workouts" />}

        {!searching && tab === 'mine' && (
          <>
            {ordered.slice(0, lead).map(mineRow)}
            {coachRows.map(c => (
              <Row key={c.id} runsheet={c.runsheet} coach badge={c.done ? undefined : 'New · made for you'} why={c.done ? undefined : c.note?.trim() || whyLine(c.runsheet)} contents={contentsLine(c.runsheet)} upNext={c.id === upNext} meta={`${runsheetMinutes(c.runsheet)} min · from ${c.coachName}${c.done ? ' · done' : ''}`} onOpen={() => onOpen(c.runsheet, c.id === upNext ? 'up_next' : 'coach')} onStart={onStart && (() => onStart(c.runsheet, c.id === upNext ? 'up_next' : 'coach'))} />
            ))}
            {ordered.slice(lead).map(mineRow)}
            <PendingRows n={pendingSaved} label="Loading saved workouts" />
            {coachRows.length === 0 && mine.length === 0 && pendingSaved === 0 && <EmptyState icon={<Bookmark />} title="No workouts yet" body="Write your own with +, or save one from Discover." action={{ label: 'Discover workouts', onClick: () => setTab('discover') }} />}
          </>
        )}

        {!searching && tab === 'discover' && (
          <>
            <div className="-mx-3 flex gap-1.5 overflow-x-auto px-3 pb-1 [scrollbar-width:none]">
              {FILTERS.map(f => (
                <Chip key={f.id} variant={filter === f.id ? 'on' : 'outline'} onClick={() => setFilter(f.id)} className="h-11 shrink-0 px-4">
                  {f.label}
                </Chip>
              ))}
            </div>
            {filter === 'all' &&
              groupRecs(recs).map(([reason, list]) => (
                <section key={reason} aria-label={reason} className="space-y-2">
                  <div className="px-1 pt-1 text-[12px] font-bold text-brand-ink">{reason}</div>
                  {list.map(rec => (
                    <Row key={wid(rec.runsheet)} runsheet={rec.runsheet} meta={about(rec.runsheet)} onOpen={() => onOpen(rec.runsheet, 'recommended')} />
                  ))}
                </section>
              ))}
            {catalogue}
            <PendingRows n={catalogueLoading ? 6 : 0} label="Loading workouts" />
          </>
        )}
      </div>
    </div>
  );
};
