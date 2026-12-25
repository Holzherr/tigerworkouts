import { Flame, History, ImageUp, Medal, TrendingUp, User } from 'lucide-react';
import { newRecords } from '@/features/timer/live-pr';
import { setLabel } from '@/features/results/logbook';
import { useEffect, useMemo, useState } from 'react';
import { DiscoverScreen, type DiscoverTab } from '@/features/discover/components/discover-screen';
import { uniqueById } from '@/features/discover/catalogue';
import { SignInCard } from '@/features/auth/components/sign-in-card';
import { FULL_LIBRARY } from '@/features/workouts/imported';
import { EX, withStarter } from '@/features/runsheet/fixtures';
import { copyIn, copyOnEdit, editedCopy, forLabel, lineage, makeExercise, measureOf, newWorkoutId, ofWorkout, resolveRefs, runsheetMinutes, scoreType, shortUnit, type ExerciseStep, type Runsheet } from '@/features/runsheet/model';
import { versionOf, versionsOf } from '@/features/runsheet/versions';
import { dropEmptyBlocks, settleEdit } from '@/features/runsheet/real-change';
import { lastSessionLabel, lastSessionSet, lastSetLabel, lastSets, withLastUsed } from '@/features/runsheet/last-used';
import { applyCommands, parsePlan } from '@/features/runsheet/parse-text';
import { isImage, readImport } from '@/features/runsheet/import-file';
import { appLink, CreatorScreen } from '@/features/creators/components/creator-screen';
import { musclesWorked, nameFromKey, workoutsWith } from '@/features/exercises/used-in';
import { CreatorPageSettingsScreen } from '@/features/creators/components/creator-page-settings-screen';
import { CreditedCreatorScreen } from '@/features/creators/components/credited-creator-screen';
import { creatorFor, creatorKey, creatorPath } from '@/features/creators/credited';
import { cn, plural } from '@/shared/utils/ui-utils';
import { shortDate, wallDate } from '@/shared/utils/dates';
import type { LibraryExercise } from '@/features/exercises/library';
import { SettingsSheet } from '@/features/profile/components/settings-sheet';
import { MeScreen } from '@/features/profile/components/me-screen';
import { SignOutButton } from '@/features/profile/components/sign-out-button';
import { streak, weekLine, workedFrom } from '@/features/results/effort';
import { muscleLoad } from '@/features/results/muscles';
import { ImportScreen } from '@/features/share/components/import-screen';
import { SharedWorkoutRoute } from '@/features/share/components/shared-workout-route';
import { LogImportScreen } from '@/features/results/components/log-import-screen';
import { decodeLogged, decodeShared, linkFor, shareLink, shareToast } from '@/features/share/share';
import { useCallback, useRef } from 'react';
import { fmtScore, progressed, resolveLoads, resolveTarget } from '@/features/runsheet/progression';
import type { Equipment } from '@/features/runsheet/plates';
import { ResultSheet } from '@/features/results/components/result-sheet';
import { TrainingMaxSheet } from '@/features/results/components/training-max-sheet';
import { maxLifts } from '@/features/results/training-maxes';
import { FollowAlongScreen } from '@/features/video/components/follow-along-screen';
import { TimerScreen } from '@/features/timer/components/timer-screen';
import { useRunner } from '@/features/timer/use-runner';
import * as Runner from '@/features/timer/runner';
import type { SessionOrigin, SessionResult } from '@/features/runsheet/progression';
import { IMPORTED } from '@/features/workouts/imported';
import { keepOffline, useCatalogue } from '@/features/workouts/catalogue';
// Fetched when first shown: see app/lazy.tsx.
import { ClientRoute, CoachesPage, CoachRoute, EditorScreen, ExercisePicker, Holding, ImportCsvSheet, JoinRoute, LandingScreen, MyAiCoach, MyCoaches, TimerDemo, WeekTableScreen, WorkoutPreviewScreen } from './app/lazy';
import { Button } from '@/shared/components/ui/button';
import { Sheet } from '@/shared/components/ui/sheet';
import { TabBar } from '@/shared/components/ui/tab-bar';
import { WorkoutIcon } from '@/shared/components/ui/workout-icon';
import { useUndo } from '@/shared/components/ui/undo-toast';
import { loadPending, savePending } from '@/app/pending';
import { loadNewDraft, saveNewDraft, worthKeeping } from '@/app/new-draft';
import { Contain } from '@/app/recover';
import { pageTitle } from '@/app/page-title';
import { originOf, rememberOrigin, withOrigin } from '@/features/timer/run-origin';
import { defaultIcon } from '@/features/workouts/icon';
import { useActions, useAppState } from './app/store';
import { currentUser, providers, sendCode, signInGoogle, signOut, verifyCode } from '@/features/cloud/client';
import { getDefaultRest, getMuted, getVolume, setDefaultRest, setMuted, setVolume, unlockAudio } from '@/features/timer/use-runner';
import { ghost as paceGhost, lastTimed } from '@/features/timer/pace';
import { deleteAccount, deviceFor, fetchCreator, fetchPublicWorkouts, type CreatorProfile } from '@/features/cloud/sync';
import { useCloudSync } from '@/features/cloud/use-sync';
import { SessionDetailScreen } from '@/features/results/components/session-detail-screen';
import { ExerciseHistoryScreen } from '@/features/results/components/exercise-history-screen';
import { ExerciseListScreen } from '@/features/results/components/exercise-list-screen';
import { FULL_LIBRARY as LIB } from '@/features/workouts/imported';
import { setTargets, timerTarget, today as todayFor, type Intent } from '@/features/runsheet/targets';
import { exerciseStall, workoutStall, type Stall } from '@/features/results/stall';
import { dismissStall, getDismissed, getIntent, setIntent as storeIntent, shouldAsk, suggestEnabled, suggestOn, withExercise, withWorkout } from '@/features/results/suggestions';
import { addedSets, withAddedSets } from '@/features/results/added-sets';
import { duplicateForNextWeek } from '@/features/runsheet/duplicate';
import { weekTable } from '@/features/results/week-table';
import { SuggestSheet } from '@/features/results/components/suggest-sheet';
import { TimerExtrasContext } from '@/features/timer/timer-extras';
import { alternatives } from '@/features/exercises/alternatives';
import { myAssignments, type MyAssignment } from '@/features/cloud/coaching';
import { doneBy } from '@/features/coaching/rollup';
import { passedOver } from '@/features/discover/next-up';


const TABS = [
  // The page it opens is titled Workouts, with Mine and Discover inside it (Nick, 15 Nov 2026).
  { id: 'discover', label: 'Workouts', icon: <Flame /> },
  { id: 'history', label: 'History', icon: <History /> },
  { id: 'me', label: 'Me', icon: <User /> },
] as const;
type Tab = (typeof TABS)[number]['id'];

type Route = { name: 'tab'; tab: Tab; sub?: string } | { name: 'new' } | { name: 'coaches' } | { name: 'coach'; id?: string } | { name: 'workout' | 'weeks' | 'follow' | 'result' | 'do' | 'session' | 'import' | 'log' | 'creator' | 'credited' | 'exercise' | 'join'; id: string };

const parse = (hash: string): Route => {
  const seg = hash.replace(/^#\/?/, '').split('/');
  const id = seg[1] ? decodeURIComponent(seg[1]) : '';
  if (seg[0] === 'new') return { name: 'new' };
  if (seg[0] === 'coaches') return { name: 'coaches' };
  if (seg[0] === 'coach') return { name: 'coach', id: id || undefined };
  if (seg[0] === 'join' && id) return { name: 'join', id };
  if ((seg[0] === 'w' || seg[0] === 'edit') && id) return { name: 'workout', id };
  if (seg[0] === 'weeks' && id) return { name: 'weeks', id };
  if (seg[0] === 'follow' && id) return { name: 'follow', id };
  if (seg[0] === 'result' && id) return { name: 'result', id };
  if (seg[0] === 'do' && id) return { name: 'do', id };
  if (seg[0] === 's' && id) return { name: 'session', id };
  if (seg[0] === 'c' && id) return { name: 'creator', id };
  // A credited creator (no account): its own segment, so no account handle can take its name.
  if (seg[0] === 'by' && id) return { name: 'credited', id };
  if (seg[0] === 'x' && id) return { name: 'exercise', id };
  if (seg[0] === 'import' && seg[1]) return { name: 'import', id: seg.slice(1).join('/') };
  if (seg[0] === 'log' && seg[1]) return { name: 'log', id: seg.slice(1).join('/') };
  return { name: 'tab', tab: seg[0] === 'history' || seg[0] === 'me' ? seg[0] : 'discover', sub: seg[1] };
};
const go = (path: string) => {
  location.hash = path;
};
/** Go without leaving the page behind in the history: Back from the result of a finished run must
 * not land on its timer, which would start the workout again. */
const goReplace = (path: string) => location.replace(`${location.pathname}${location.search}#${path}`);
/** A kept run's workout, or a stand-in with its id and title when the workout is gone. */
const keptSheet = (s: Runner.RunState, lookup: (id: string) => Runsheet | undefined): Runsheet => lookup(s.runsheetId) ?? { id: s.runsheetId, title: s.title, items: [] };
const ago = (ms: number) => {
  const m = Math.max(1, Math.round(ms / 60000));
  return m < 90 ? `${m} min ago` : `${Math.round(m / 60)} h ago`;
};
const wid = (r: Runsheet) => r.id ?? r.title;
const LANDING_KEY = 'tiger:landing-seen';
const back = (fallback: string) => (history.length > 1 ? history.back() : go(fallback));
const exerciseLink = (key: string) => `/x/${encodeURIComponent(key)}`;
const usesRelativeLoads = (r: Runsheet) => r.items.some(i => (i.kind === 'block' ? i.steps : i.kind === 'ref' ? [] : [i]).some(s => s.kind === 'exercise' && (s.targetPct !== undefined || s.loadFactor !== undefined)));

export default function App() {
  const st = useAppState();
  const act = useActions();
  const cloud = useCloudSync();
  // The catalogue arrives after first paint; until then `all` holds the person's own workouts and
  // the catalogue ones kept on this device (saved, in progress, recently done).
  const cat = useCatalogue();
  const catLoading = !cat.ready && !cat.failed;
  const [remote, setRemote] = useState<Runsheet[]>([]);
  const [remoteLoaded, setRemoteLoaded] = useState(false);
  useEffect(() => {
    fetchPublicWorkouts().then(setRemote).catch(() => {}).finally(() => setRemoteLoaded(true));
  }, [cloud.user]);
  // Workouts a coach sent this account (migration 0008); they open and run like any other, never synced as its own.
  const [fetched, setAssigned] = useState<MyAssignment[]>([]);
  const [coachTick, setCoachTick] = useState(0);
  useEffect(() => {
    if (cloud.user) myAssignments().then(setAssigned).catch(() => setAssigned([]));
    // After each sync too: a workout your AI coach just made arrives with one.
  }, [cloud.user, coachTick, st.lastSync]);
  const assigned = useMemo(() => (cloud.user ? fetched : []), [cloud.user, fetched]);
  const [route, setRoute] = useState<Route>(() => parse(location.hash));
  // The list the current workout was opened from. Set by every path into /w/:id, cleared whenever a
  // tab shows, so a Repeat or a Me-tab card after a Discover visit cannot inherit a stale origin.
  const [from, setFrom] = useState<SessionOrigin | undefined>();
  useEffect(() => {
    const on = () => {
      const r = parse(location.hash);
      setRoute(r);
      if (r.name === 'tab') setFrom(undefined);
      // What the timer handed the result sheet belongs to that visit: left, it must not stand in
      // for a later one (the row itself was logged when the run ended).
      if (r.name !== 'result') setPending(null);
    };
    addEventListener('hashchange', on);
    return () => removeEventListener('hashchange', on);
  }, []);

  const all = useMemo(() => {
    // Yours first, then a coach's, public ones, the catalogue: an id met again is the same workout.
    return uniqueById([...withStarter(st.workouts, st.results), ...assigned.flatMap(a => (a.workout ? [a.workout] : [])), ...remote, ...IMPORTED.map(w => w.runsheet)]);
  }, [st.workouts, st.results, remote, assigned, cat]);
  const byId = useMemo(() => new Map(all.map(r => [wid(r), r])), [all]);
  const lookup = (id: string) => byId.get(id);
  // The tab's title follows the page: a shared workout, a second tab and the browser's history read apart.
  useEffect(() => {
    document.title = pageTitle(route, { workout: id => byId.get(id)?.title, exercise: k => (LIB[k] ?? st.exercises[k])?.name, session: id => st.results.find(x => x.id === id)?.title });
  }, [route, byId, st.exercises, st.results]);
  const refTitle = (id: string) => byId.get(id)?.title;
  const resolve = (s: ExerciseStep) => resolveTarget(s, st.trainingMaxes, st.bodyweightKg, st.equipment);
  // Step ids are per workout, so "last time" on a row is read against the workout it is in.
  const lastTime = (r: Runsheet) => (s: ExerciseStep) => lastSessionLabel(st.results, s, r);
  const lastSetHint = (r: Runsheet) => (s: ExerciseStep, round: number) => lastSetLabel(lastSessionSet(st.results, s, round, r), s.exercise.unit);

  // exercise picker as a promise so the editor can await a pick
  const [pickerOpen, setPickerOpen] = useState(false);
  const pickResolve = useRef<((e: LibraryExercise | null) => void) | null>(null);
  const library = useMemo(() => ({ ...LIB, ...st.exercises }), [st.exercises, cat]);
  useEffect(() => {
    const run = Runner.loadPersisted()?.state.runsheetId;
    keepOffline([...st.saved, ...(run ? [run] : []), ...st.results.slice(0, 30).map(r => r.runsheetId), ...st.results.slice(-30).map(r => r.runsheetId)]);
  }, [cat, st.saved, st.results]);
  const usage = useMemo(() => {
    const u: Record<string, number> = {};
    for (const w of all) for (const it of w.items) for (const s of it.kind === 'block' ? it.steps : it.kind === 'ref' ? [] : [it]) if (s.kind === 'exercise') u[s.exercise.key] = (u[s.exercise.key] ?? 0) + 1;
    return u;
  }, [all]);
  const pick = useCallback((): Promise<ExerciseStep | null> => new Promise(res => { pickResolve.current = e => res(e ? makeExercise(e) : null); setPickerOpen(true); }), []);
  const picker = <ExercisePicker open={pickerOpen} onOpenChange={o => { setPickerOpen(o); if (!o) { pickResolve.current?.(null); pickResolve.current = null; } }} library={library} usage={usage} onPick={e => { pickResolve.current?.(e); pickResolve.current = null; }} onCreate={act.addExercise} owner={currentUser()?.id} />;
  const [settingsOpen, setSettingsOpen] = useState(false);
  const [importOpen, setImportOpen] = useState(false);
  const [volume, setVol] = useState(getVolume);
  const [defaultRest, setRest] = useState(getDefaultRest);
  // Google shows on the sign-in card only when the Supabase project has the provider enabled.
  const [google, setGoogle] = useState(false);
  useEffect(() => {
    providers().then(p => setGoogle(!!p.google));
  }, []);
  useEffect(() => {
    if (cloud.user) act.setSignedIn(true);
  }, [cloud.user, act]);
  // The landing page shows once: after any way off it, a guest's Discover is Discover, not the
  // landing page again. A new key; nothing older is renamed.
  const [seenLanding, setSeenLanding] = useState(() => {
    try {
      return localStorage.getItem(LANDING_KEY) === '1';
    } catch {
      return false;
    }
  });
  const leaveLanding = (path: string) => {
    try {
      localStorage.setItem(LANDING_KEY, '1');
    } catch {
      /* private mode */
    }
    setSeenLanding(true);
    go(path);
  };
  const [pasteOpen, setPasteOpen] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const say = (m: string) => { setToast(m); setTimeout(() => setToast(null), 2500); };
  // Hide on the notice that a kept session could not be read: the flag is the runner's, this redraws.
  const [, setLostHidden] = useState(0);
  const told = (m: string | null) => void (m && say(m));
  const invite = async () => { const out = await shareLink('TigerWorkouts', location.origin + location.pathname); told(shareToast(out)); };
  // A new workout not saved yet, and what the timer recorded for the result sheet. Each
  // belongs to one workout: left over from another, it must not stand in for this one.
  const [drafted, setDrafted] = useState<{ for: string; r: Runsheet } | null>(null);
  const draftOf = (id: string) => (drafted?.for === id ? drafted.r : null);
  const draftFor = (id: string) => (r: Runsheet | null) => setDrafted(r && { for: id, r });
  // An edit of a workout that is not yours, held on its page until a block is closed or the page is
  // left: only then, and only if something real changed, is your copy made (review D18).
  const [held, setHeld] = useState<{ for: string; r: Runsheet } | null>(null);
  // Review round 2, U6: a coach names themselves before the first invite, a client before Accept.
  // Synced at once, so the other side reads it from the profile straight away.
  const setName = async (name: string) => {
    act.setProfile({ name });
    await cloud.syncNow();
  };
  const makeCopy = (next: Runsheet, original: Runsheet) => {
    const copy = copyOnEdit(next, original, newWorkoutId(), st.name);
    act.saveWorkout({ ...copy, icon: copy.icon ?? defaultIcon(copy.id!) });
    return copy.id!;
  };
  // Leaving a workout's page any way (Back, a link, the browser's own Back) closes its edit: a held
  // change becomes your copy if it is a real one, and an empty block left on your own is dropped.
  const lastPage = useRef<string | undefined>(undefined);
  useEffect(() => {
    const at = route.name === 'workout' ? route.id : undefined;
    const left = lastPage.current;
    lastPage.current = at;
    if (held && held.for !== at) {
      const original = byId.get(held.for);
      const kept = original && settleEdit(held.r, original);
      if (kept) makeCopy(kept, original);
      setHeld(null);
    }
    if (!left || left === at) return;
    const mine = st.workouts.find(w => w.id === left);
    if (mine && dropEmptyBlocks(mine) !== mine) act.saveWorkout(dropEmptyBlocks(mine));
    // Only a change of page settles; what the page holds is read as it is then.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [route]);
  // Kept on the device while the result sheet is open, so a reload there still edits the logged row.
  const [pending, setPendingState] = useState<Partial<SessionResult> | null>(() => (parse(location.hash).name === 'result' ? loadPending() : (savePending(null), null)));
  const setPending = (p: Partial<SessionResult> | null) => (savePending(p), setPendingState(p));
  // The workout whose kept run the Discover card asked to resume: that one picks up without asking.
  const [resumeFor, setResumeFor] = useState<string | null>(null);
  const open = (r: Runsheet, origin?: SessionOrigin) => (setFrom(origin), go(`/w/${encodeURIComponent(wid(r))}`));
  const [tmOpen, setTmOpen] = useState(false);
  const [intent, setIntentState] = useState<Intent>(getIntent);
  const [dismissed, setDismissed] = useState<string[]>(getDismissed);
  const dismiss = (s: Stall) => setDismissed(dismissStall(s.id));
  // No stall cards while suggestions are off.
  const live = (s: Stall | undefined) => (s && suggestEnabled(st.suggestions) && !dismissed.includes(s.id) ? s : undefined);
  // The setup question, asked before the first workout with a loaded lift starts; the id is the workout waiting to start.
  const [askFor, setAskFor] = useState<string | null>(null);
  // A stall for one exercise. The swap is the first alternative the load carries over to, so a
  // loaded lift is not offered a bodyweight move; failing that, the first alternative.
  const stallOf = (key: string) => {
    const ex = library[key] ?? { key, name: key, unit: '', step: 1 };
    return live(exerciseStall(st.results, ex, new Date(), load => {
      const all = alternatives(key, load, library, 20, st.equipment);
      const a = all.find(x => x.target !== undefined) ?? all[0];
      return a && { key: a.exercise.key, name: a.exercise.name, target: a.target, unit: shortUnit(a.exercise.unit) };
    }));
  };

  const overlay = (
    <>
      {picker}
      {toast && <div role="status" className="pointer-events-none fixed inset-x-0 bottom-20 z-50 flex justify-center"><div className="rounded-full bg-night px-4 py-2 text-[13px] font-semibold text-white shadow-lift">{toast}</div></div>}
    </>
  );
  // phone-first screens sit in a centred 480px column on larger screens
  const frame = 'mx-auto h-dvh w-full max-w-[480px] md:border-x md:border-line md:shadow-[0_0_60px_-20px_rgba(15,23,42,.25)]';
  const shell = (tab: Tab, body: React.ReactNode) => (
    <div className="min-h-dvh bg-line-soft md:bg-[radial-gradient(circle_at_top,rgba(255,77,46,.08),transparent_60%)]">
      <div className={`flex flex-col ${frame}`}>
        <div className="min-h-0 flex-1">{body}</div>
        <TabBar items={TABS} active={tab} onSelect={t => go(`/${t}`)} />
        {overlay}
      </div>
    </div>
  );
  const full = (body: React.ReactNode) => (
    <div className="min-h-dvh bg-line-soft">
      <div className={`relative ${frame}`}>
        {body}
        {overlay}
      </div>
    </div>
  );
  const tmSheet = (r?: Runsheet) => (
    <Sheet open={tmOpen} onOpenChange={setTmOpen} title="Training maxes">
      <TrainingMaxSheet runsheet={r} exercises={r ? undefined : maxLifts(all, st.trainingMaxes, k => EX[k] ?? library[k] ?? { key: k, name: k, unit: 'kg', step: 2.5 })} values={st.trainingMaxes} onChange={act.setTrainingMaxes} bodyweightKg={st.bodyweightKg} onBodyweightChange={act.setBodyweight} />
    </Sheet>
  );

  const signInCard = (title: string, reasons: string[]) => <SignInCard title={title} reasons={reasons} onSendCode={sendCode} onVerify={async (e, c) => { await verifyCode(e, c); act.setSignedIn(true); }} onGoogle={google ? signInGoogle : undefined} />;
  if (route.name === 'coaches') {
    return (
      <div className="h-dvh">
        <CoachesPage onBack={() => back('/discover')} onStart={() => go('/coach')} shots={{ dashboard: 'media/coaches/dashboard.png', client: 'media/coaches/client.png', join: 'media/coaches/join.png' }} />
      </div>
    );
  }
  if (route.name === 'join') {
    return full(<JoinRoute key={route.id} code={route.id} signedIn={!!cloud.user} myName={st.name} onSetName={setName} signIn={signInCard('Sign in to accept', ['A free account; no password, we email you a 6-digit code', 'Same account as the iPhone app'])} onAccepted={() => setCoachTick(t => t + 1)} onContinue={() => go('/discover')} />);
  }
  if (route.name === 'coach' && route.id && cloud.user) {
    const mine = st.workouts.filter(w => w.id);
    // Review round 2, U5: saved and catalogue workouts go as the coach's copy (one per original).
    const ownCopy = (r: Runsheet) => {
      const had = copyIn(st.workouts, r);
      if (had) return had.id!;
      const copy = editedCopy(r, r, newWorkoutId(), st.name);
      act.saveWorkout({ ...copy, icon: copy.icon ?? defaultIcon(copy.id!) });
      return copy.id!;
    };
    const savedOthers = st.saved.flatMap(id => (byId.get(id) && !st.workouts.some(w => w.id === id) ? [byId.get(id)!] : []));
    return full(<ClientRoute key={route.id} clientId={route.id} me={cloud.user.id} workouts={mine} saved={savedOthers} catalogue={IMPORTED.map(w => w.runsheet)} ownCopy={ownCopy} lookup={lookup} exercise={k => ({ name: library[k]?.name ?? k, unit: library[k]?.unit ?? '' })} onBack={() => go('/coach')} onNewWorkout={() => go('/new')} syncNow={cloud.syncNow} say={say} />);
  }
  if (route.name === 'coach') {
    return full(<CoachRoute signedIn={!!cloud.user} myName={st.name} onSetName={setName} signIn={signInCard('Sign in to coach', ['Your clients link to your account', 'No password: we email you a 6-digit code'])} onOpenClient={id => go(`/coach/${encodeURIComponent(id)}`)} onHowItWorks={() => go('/coaches')} onBack={() => go('/me')} say={say} />);
  }
  // The workout week by week, with the workouts it was duplicated from or into (review D9).
  const weeksOf = (w: Runsheet) => weekTable(w, st.results, st.workouts, k => library[k]?.name ?? k, k => library[k]?.unit);
  if (route.name === 'workout') {
    const found = byId.get(route.id);
    // Someone's own workout (u-…) not loaded yet: ask the server for it. A hidden row is private, or,
    // to a signed-out browser, maybe its own and not visible until sign-in.
    if (!found && route.id.startsWith('u-'))
      return shell('discover', <SharedWorkoutRoute key={route.id} id={route.id} signedIn={!!cloud.user} signIn={signInCard('Sign in to see this workout', ['It is saved in your TigerWorkouts account', 'No password: we email you a 6-digit code'])} onFound={r => setRemote(rs => [r, ...rs.filter(x => x.id !== r.id)])} onBack={() => go('/discover')} />);
    if (!found) return shell('discover', catLoading ? <Holding label="Loading workout" /> : <Missing />);
    const foundOwn = st.workouts.some(w => w.id === wid(found));
    // One copy per original: once you have a copy, the original's page is your copy's page.
    const base = (!foundOwn && copyIn(st.workouts, found)) || found;
    const id = wid(base);
    // A "Just this time" change is held here until the session that runs it (or Undo).
    const once = draftOf(id);
    const own = st.workouts.some(w => w.id === id);
    const pendingEdit = !own && held?.for === id ? held.r : null;
    const r = once ?? pendingEdit ?? base;
    const versions = versionsOf(st.results, base);
    const done = st.results.some(ofWorkout(base));
    const stall = suggestOn(st.suggestions, r) ? live(workoutStall(r, st.results, new Date())) : undefined;
    // Saves it now: yours in place, anyone else's as your copy, whose page this then is.
    const keep = (next: Runsheet, stay = true): string => {
      setDrafted(null);
      setHeld(null);
      if (own) return (act.saveWorkout(next), id);
      const copyId = makeCopy(next, base);
      if (stay) goReplace(`/w/${encodeURIComponent(copyId)}`);
      return copyId;
    };
    // The page is the one editor: yours saves as it is changed; a change to anyone else's is held
    // until its block is closed.
    const edit = (next: Runsheet) => {
      setDrafted(null);
      if (own) return act.saveWorkout(next);
      setHeld({ for: id, r: next });
    };
    // A block's Done, or Start: keeps a real change and drops the rest. The id the workout is under after it.
    const settle = (stay = true): string => {
      const kept = settleEdit(pendingEdit ?? base, base);
      if (!kept) return (setHeld(null), id);
      return keep(kept, stay);
    };
    const startRun = () => { const to = askFor ?? id; setAskFor(null); go(`/do/${encodeURIComponent(to)}`); };
    return full(
      <>
        <SuggestSheet mode="ask" open={askFor !== null} onOpenChange={o => !o && startRun()} prefs={st.suggestions} onChange={p => (act.setSuggestions(p), startRun())} />
        <WorkoutPreviewScreen
          // A page per workout, so the Edit question does not carry over to the next one; your copy
          // keys as its original, so the first edit (which makes it) keeps the page and its sheet open.
          key={base.copyOf ?? id}
          runsheet={r}
          today={todayFor(resolveRefs(r, lookup), st.results, intent, st.equipment, st.suggestions)}
          stall={stall}
          onDismissStall={stall ? () => dismiss(stall) : undefined}
          history={st.results.filter(ofWorkout(r))}
          lastTime={lastTime(r)}
          onBlockDone={() => settle()}
          editor={{ onChange: edit, onPickExercise: pick, onSwapExercise: pick, resolveTarget: resolve, hintFor: lastTime(r), setHintFor: lastSetHint(r), equipment: st.equipment, refTitle, autoRest: defaultRest, historyFor: s => (st.results.some(x => x.steps.some(y => y.exerciseKey === s.exercise.key)) ? () => go(exerciseLink(s.exercise.key)) : undefined) }}
          onChangeOnce={done ? draftFor(id) : undefined}
          variant={once ? { onKeep: () => keep(dropEmptyBlocks(once)), onDiscard: () => setDrafted(null) } : undefined}
          versions={versions}
          onRunVersion={v => (unlockAudio(), setDrafted({ for: id, r: { ...base, items: v.items } }), go(`/do/${encodeURIComponent(id)}`))}
          onMakeBase={v => (keep({ ...base, items: v.items }), say('This version is the workout now'))}
          mergeTargets={own ? st.workouts.filter(w => w.id !== id).sort((a, b) => Number(b.title === base.title) - Number(a.title === base.title)).map(w => ({ id: w.id!, title: w.title, minutes: runsheetMinutes(w) })) : undefined}
          onDuplicate={() => { const d = duplicateForNextWeek(pendingEdit ?? base, newWorkoutId(), st.name || undefined); setHeld(null); setDrafted(null); act.saveWorkout({ ...d, icon: d.icon ?? defaultIcon(d.id!) }); say('Duplicated · now editing the copy'); go(`/w/${encodeURIComponent(d.id!)}`); }}
          onMergeInto={own ? into => (act.mergeWorkout(id, into), say('Merged: kept as your version'), goReplace(`/w/${encodeURIComponent(into)}`)) : undefined}
          onBack={() => (setDrafted(null), go('/discover'))}
          onStart={() => { unlockAudio(); if (drafted?.for !== id) setDrafted(null); const to = once ? id : settle(false); if (shouldAsk(st.suggestions, r)) setAskFor(to); else go(`/do/${encodeURIComponent(to)}`); }}
          suggestions={{ on: suggestOn(st.suggestions, base), enabled: suggestEnabled(st.suggestions), onChange: on => act.setSuggestions(withWorkout(st.suggestions, base, on)) }}
          weekByWeek={{ table: weeksOf(r), onOpen: () => go(`/weeks/${encodeURIComponent(id)}`) }}
          onFollowAlong={r.video ? () => go(`/follow/${encodeURIComponent(id)}`) : undefined}
          onLogOnly={() => go(`/result/${encodeURIComponent(once ? id : settle(false))}`)}
          onSave={() => act.toggleSaved(id)}
          saved={st.saved.includes(id)}
          onShare={async () => {
            const listed = !!base.public || IMPORTED.some(w => w.runsheet.id === base.id);
            // A private workout of yours, on your account: it opens for anyone with its short link
            // from now on (review round 2, U4). The share sheet opens at once, in the tap.
            const byLink = !listed && own && !!cloud.user;
            if (byLink && !base.unlisted) {
              act.saveWorkout({ ...base, unlisted: true });
              cloud.syncNow();
            }
            const out = await shareLink(base.title, linkFor(base, listed || byLink));
            told(shareToast(out, byLink));
          }}
          onCreator={creatorKey(r) ? () => go(creatorPath(creatorKey(r)!)) : r.ownerId || (cloud.user && st.workouts.some(w => w.id === wid(r))) ? () => go(`/c/${r.ownerId ?? cloud.user!.id}`) : undefined}
          onTogglePublic={cloud.user && st.workouts.some(w => w.id === wid(r)) ? () => { act.saveWorkout({ ...base, public: !base.public, ...(base.public ? { unlisted: undefined } : {}) }); say(base.public ? 'Private now' : 'On your public page'); } : undefined}
          appHref={appLink(`w/${encodeURIComponent(wid(r))}`)}
          onDelete={st.workouts.some(w => w.id === wid(r)) ? () => { act.deleteWorkout(wid(r)); if (st.saved.includes(wid(r))) act.toggleSaved(wid(r)); say('Workout deleted'); go('/discover/saved'); } : undefined}
        />
      </>
    );
  }
  if (route.name === 'creator') {
    return full(<CreatorRoute key={route.id} id={route.id} onOpen={r => open(r)} onShare={async () => { const out = await shareLink('TigerWorkouts', location.href); told(shareToast(out)); }} />);
  }
  if (route.name === 'credited') {
    const creator = creatorFor(all, route.id) ?? null;
    return full(<CreditedCreatorScreen key={route.id} creator={creator} loading={!creator && !remoteLoaded} onBack={() => back('/discover')} onOpen={r => open(r)} onShare={async () => { const out = await shareLink(creator?.name ?? 'TigerWorkouts', location.href); told(shareToast(out)); }} />);
  }
  if (route.name === 'new') {
    // Kept on the device as it is written, as iOS autosaves it: a reload brings it back (new-draft.ts).
    const r: Runsheet = draftOf('new') ?? loadNewDraft() ?? { title: '', creator: st.name || undefined, items: [] };
    const edit = (x: Runsheet | null) => (saveNewDraft(x), draftFor('new')(x));
    const saveMine = (): Runsheet => {
      const title = r.title.trim() || 'My workout';
      const id = newWorkoutId();
      const mine: Runsheet = { ...dropEmptyBlocks(r), id, title, createdAt: new Date().toISOString(), creator: st.name || undefined, source: { title, author: st.name || undefined, kind: 'user' }, program: undefined, icon: r.icon ?? defaultIcon(id) };
      act.saveWorkout(mine);
      setDrafted(null);
      saveNewDraft(null);
      return mine;
    };
    return full(
      <>
        <EditorScreen
          runsheet={r}
          onChange={edit}
          onPickExercise={pick}
          onSwapExercise={pick}
          onBack={() => (setDrafted(null), go('/discover/saved'))}
          onDiscard={() => (edit(null), go('/discover/saved'))}
          onReset={() => edit(null)}
          onSaveAsMine={() => { const m = saveMine(); say('Saved to My workouts'); go(`/w/${encodeURIComponent(m.id!)}`); }}
          onSaveAndLeave={() => (saveMine(), say('Saved to My workouts'), go('/discover/saved'))}
          onStart={() => { unlockAudio(); const m = saveMine(); go(`/do/${encodeURIComponent(m.id!)}`); }}
          resolveTarget={resolve}
          hintFor={lastTime(r)}
          setHintFor={lastSetHint(r)}
          equipment={st.equipment}
          refTitle={refTitle}
          autoRest={defaultRest}
          dirty={worthKeeping(r)}
          mode="author"
          onTextChange={t => { const out = applyCommands(r, t, library); edit(out.runsheet); say(out.applied.length ? out.applied.join(' · ') : `Didn't understand “${t}”`); }}
          onPastePlan={() => setPasteOpen(true)}
        />
        <PasteSheet open={pasteOpen} onOpenChange={setPasteOpen} library={library} onUse={items => { edit({ ...r, items }); setPasteOpen(false); }} />
      </>
    );
  }
  if (route.name === 'follow') {
    const r = byId.get(route.id);
    if (!r) return shell('discover', catLoading ? <Holding label="Loading workout" /> : <Missing />);
    return full(
        <FollowAlongScreen runsheet={r} onBack={() => go(`/w/${encodeURIComponent(route.id)}`)} onFinish={() => go(`/result/${encodeURIComponent(route.id)}`)} />
    );
  }
  if (route.name === 'import') {
    const shared = decodeShared(route.id);
    return full(<ImportScreen runsheet={shared} onSave={r => { const mine = { ...r, public: false, ownerId: undefined, id: newWorkoutId(), source: { ...(r.source ?? { title: r.title, kind: 'user' as const }), kind: 'user' as const, author: r.creator } }; act.saveWorkout(mine); open(mine, 'link'); }} onDiscard={() => go('/discover')} />);
  }
  if (route.name === 'log') {
    const logged = decodeLogged(route.id);
    return full(
      <LogImportScreen
        result={logged}
        exercise={k => library[k] ?? { key: k, name: k, unit: '', step: 1 }}
        onSave={res => {
          // The link's id keeps a second open from logging it twice; it never replaces a session already here.
          if (res.id && st.results.some(x => x.id === res.id)) {
            say('Already in History');
            return go('/history');
          }
          act.addResult(res);
          say('Workout saved');
          go('/history');
        }}
        onDiscard={() => go('/history')}
      />
    );
  }
  if (route.name === 'do') {
    const r = draftOf(route.id) ?? byId.get(route.id);
    if (!r) return shell('discover', catLoading ? <Holding label="Loading workout" /> : <Missing />);
    // Refs inlined, last time's loads carried in, a program's rules applied to them (+2.5 kg after
    // a clean session, the deload after repeated misses), then % of a training max and × bodyweight
    // worked out, so the timer shows and logs a weight for every loaded set.
    const seeded = (x: Runsheet) => withLastUsed(x, st.results, setTargets(x, st.results, intent, st.equipment, st.suggestions));
    const prepare = (x: Runsheet) => resolveLoads(progressed(seeded(resolveRefs(x, lookup)), st.results, st.trainingMaxes, st.equipment), st.trainingMaxes, st.bodyweightKg, st.equipment);
    const run = prepare(r);
    // Run with a "Just this time" change or a version: what it ran is kept with the session. Both
    // sides as written, before last time's loads go in, so a version never holds the app's fill-ins.
    const saved = byId.get(route.id);
    const version = saved && r !== saved ? versionOf(r, saved, saved) : undefined;
    const tag = (res: SessionResult): SessionResult => ({ ...res, runsheetId: wid(r), ...(version ? { version } : {}) });
    return <RunRoute key={route.id} runsheet={run} once={version ? r : undefined} versionFor={sheet => (saved ? versionOf(sheet, saved, saved) : undefined)} onKeptSheet={sheet => setDrafted({ for: route.id, r: sheet })} results={st.results} intent={intent} equipment={st.equipment} library={library} resume={resumeFor === route.id} origin={from} lookup={lookup} onLogKept={act.addResult} onResumeKept={id => (setDrafted(null), setResumeFor(id), goReplace(`/do/${encodeURIComponent(id)}`))} onLog={res => act.addResult(tag(res))} onFinish={res => (setResumeFor(null), setPending(tag(res)), goReplace(`/result/${encodeURIComponent(route.id)}`))} onExit={() => (setResumeFor(null), Runner.clearPersisted(), go(`/w/${encodeURIComponent(route.id)}`))} />;
  }
  if (route.name === 'session') {
    const res = st.results.find(x => x.id === route.id);
    if (!res) return shell('history', <Missing what="Session" home={{ label: 'Back to History', path: '/history' }} />);
    const r = byId.get(res.runsheetId);
    return full(
        <SessionDetailScreen
          result={res}
          runsheet={r}
          exercise={k => library[k] ?? { key: k, name: k, unit: '', step: 1 }}
          history={st.results}
          bodyweightKg={st.bodyweightKg}
          loadDevice={cloud.user ? () => deviceFor(res) : undefined}
          onBack={() => go('/history')}
          onChange={p => act.updateResult(res.id!, p)}
          onDelete={() => (act.deleteResult(res.id!), go('/history'))}
          onRepeat={r ? () => open(r, 'history') : undefined}
          onExercise={k => go(exerciseLink(k))}
        />
    );
  }
  if (route.name === 'weeks') {
    const found = byId.get(route.id);
    if (!found) return shell('discover', catLoading ? <Holding label="Loading workout" /> : <Missing />);
    return full(<WeekTableScreen key={route.id} title={found.title} table={weeksOf(found)} onBack={() => back(`/w/${encodeURIComponent(route.id)}`)} onExercise={k => go(exerciseLink(k))} suggestions={{ on: suggestOn(st.suggestions, found), enabled: suggestEnabled(st.suggestions), onChange: on => act.setSuggestions(withWorkout(st.suggestions, found, on)) }} />);
  }
  if (route.name === 'exercise') {
    const ex = library[route.id] ?? { key: route.id, name: nameFromKey(route.id), unit: '', step: 1 };
    const stall = stallOf(route.id);
    const group = LIB[route.id]?.group ?? library[route.id]?.group;
    const using = workoutsWith(route.id, all, new Set(st.workouts.map(wid)));
    const usedIn = { total: using.length, top: using.slice(0, 3).map(r => ({ id: wid(r), title: r.title, meta: [`${runsheetMinutes(r)} min`, r.source?.author ?? r.creator].filter(Boolean).join(' · ') })) };
    return full(<ExerciseHistoryScreen key={route.id} exercise={ex} group={group} muscles={musclesWorked(ex.name, group)} usedIn={usedIn} onWorkout={id => go(`/w/${encodeURIComponent(id)}`)} results={st.results} onBack={() => back('/history/exercises')} onSession={id => go(`/s/${encodeURIComponent(id)}`)} stall={stall} onDismissStall={stall ? () => dismiss(stall) : undefined} onExercise={k => go(exerciseLink(k))} progress={suggestEnabled(st.suggestions) && ex.unit && shortUnit(ex.unit) !== 'kph' && !measureOf(ex.unit) ? { own: st.suggestions?.exercises?.[ex.key], account: st.suggestions?.mode ?? 'reps', onChange: m => act.setSuggestions(withExercise(st.suggestions, ex.key, m)) } : undefined} />);
  }
  if (route.name === 'result') {
    const r = draftOf(route.id) ?? byId.get(route.id);
    if (!r) return shell('discover', catLoading ? <Holding label="Loading workout" /> : <Missing />);
    // What the timer recorded, if it was this workout's run.
    const logged = pending && pending.runsheetId === wid(r) ? pending : null;
    // Sets added with + Add set, on a workout of your own run as written: Update workout puts them on it.
    const own = logged && !logged.version ? st.workouts.find(w => w.id === wid(r)) : undefined;
    const added = own && logged ? addedSets(own, logged) : {};
    const plus = Object.values(added).reduce((a, b) => a + b, 0);
    return full(
      <>
        <ResultSheet
          runsheet={r}
          history={st.results.filter(ofWorkout(r))}
          allResults={st.results}
          trainingMaxes={st.trainingMaxes}
          bodyweightKg={st.bodyweightKg}
          initial={logged ?? undefined}
          startedFrom={from ?? logged?.startedFrom}
          intent={intent}
          suggest={st.suggestions}
          added={plus && own ? { count: plus, onUpdate: () => act.saveWorkout(withAddedSets(own, added)) } : undefined}
          equipment={st.equipment}
          onBodyweight={st.bodyweightKg === undefined && !st.bodyweightAsked ? kg => (kg === undefined ? act.skipBodyweight() : act.setBodyweight(kg)) : undefined}
          onCancel={() => {
            // The timer logged the session the moment it ended: Discard takes that row out again.
            if (logged?.id) act.deleteResult(logged.id);
            setPending(null);
            setDrafted(null);
            goReplace(`/w/${encodeURIComponent(route.id)}`);
          }}
          onSave={(res, next) => {
            act.addResult({ ...res, runsheetId: wid(r) });
            const tm = { ...st.trainingMaxes };
            for (const n of next) if (n.to !== undefined && n.reason.includes('training max')) tm[n.exerciseKey] = n.to;
            act.setTrainingMaxes(tm);
            setDrafted(null);
            setPending(null);
            say('Workout saved');
            goReplace('/history');
          }}
        />
        {usesRelativeLoads(r) && (
          <>
            <Button variant="text" size="inline" onClick={() => setTmOpen(true)} className="absolute top-3 right-3 z-10">
              Training maxes
            </Button>
            {tmSheet(r)}
          </>
        )}
      </>
    );
  }

  const tab: Tab = route.name === 'tab' ? route.tab : 'discover';
  const sub = route.name === 'tab' ? route.sub : undefined;
  if (tab === 'history' && sub === 'exercises') {
    return shell('history', <ExerciseListScreen results={st.results} exercise={k => library[k] ?? { key: k, name: k, unit: '', step: 1 }} onBack={() => go('/history')} onOpen={k => go(exerciseLink(k))} />);
  }
  if (tab === 'history') {
    return shell(
      'history',
      <div className="flex h-full flex-col bg-canvas">
        <header className="safe-top bg-surface px-4 pt-3 pb-2">
          <div className="flex items-center justify-between">
            <h1 className="text-[22px] font-extrabold">History</h1>
            {st.results.some(r => r.steps.length) && (
              <Button variant="text" size="sm" onClick={() => go('/history/exercises')}>
                Exercises
              </Button>
            )}
          </div>
        </header>
        <div className="min-h-0 flex-1 space-y-2 overflow-y-auto px-3 py-3">
          {st.results.length > 0 && (() => {
            // The week so far, moved here from home (17 Oct 2026).
            const s = streak(st.results);
            return (
              <div aria-label="Week so far" className="flex items-center gap-2 rounded-card border border-line bg-surface px-3 py-2.5 text-[13px]">
                <TrendingUp className="size-4 shrink-0 text-brand-ink" />
                <span className="font-bold">{weekLine(s)}</span>
                <span className="text-muted">· {s.total} all time</span>
              </div>
            );
          })()}
          <div className="px-1 text-[11px] font-bold tracking-widest text-muted uppercase">{sub === 'week' ? 'Last 7 days' : 'Sessions'}</div>
          {st.results.length === 0 && <div className="py-10 text-center text-[13px] text-muted">No sessions yet. Finish a workout and it lands here.</div>}
          {!cloud.user && st.results.length > 0 && (
            <button type="button" onClick={() => go('/me')} className="block w-full px-1 text-left text-[12px] text-muted">
              Kept on this device. <span className="font-bold text-brand-ink">Sign in</span> to sync them to your account.
            </button>
          )}
          {st.results.filter(r => sub !== 'week' || Date.now() - Date.parse(r.startedAt) < 7 * 864e5).map((res, i) => {
            const r = byId.get(res.runsheetId);
            return (
              <button key={res.id ?? i} type="button" onClick={() => go(`/s/${encodeURIComponent(res.id ?? '')}`)} className="flex w-full items-center gap-3 rounded-card border border-line bg-surface px-3 py-2 text-left">
                {r && <WorkoutIcon runsheet={r} size={36} />}
                <div className="min-w-0 flex-1">
                  <div className="truncate text-[14px] font-bold">{res.title ?? r?.title ?? res.runsheetId}</div>
                  <div className="text-[12px] text-muted">{shortDate(wallDate(res))}{res.durationSec ? ` · ${Math.round(res.durationSec / 60)} min` : res.activity ? ` · ${res.activity.minutes} min` : ''}{res.completed === false && !res.capped ? ' · stopped early' : ''}{res.rpe ? ` · effort ${res.rpe}` : ''}</div>
                </div>
                <div className="text-[15px] font-extrabold tabular-nums">{r ? fmtScore(scoreType(r), res.score, res.scoreText) : (res.scoreText ?? '')}</div>
              </button>
            );
          })}
        </div>
      </div>
    );
  }
  if (tab === 'me' && sub === 'creator' && cloud.user) {
    return shell('me', <CreatorPageSettingsScreen publicCount={st.workouts.filter(w => w.public).length} onOpenPage={key => go(`/c/${encodeURIComponent(key)}`)} onBack={() => go('/me')} />);
  }
  if (tab === 'me') {
    const since = Date.now() - 28 * 864e5;
    const load = muscleLoad(st.results.filter(r => Date.parse(r.startedAt) >= since).flatMap(r => workedFrom(r, byId.get(r.runsheetId), k => ({ name: library[k]?.name ?? k, group: library[k]?.group }))));
    // Refused (a session not pushed yet): the reason comes back and the account stays signed in.
    // Both buttons show it under themselves.
    const out = async () => {
      const held = await signOut();
      if (held) return held;
      setSettingsOpen(false);
      go('/discover');
    };
    return shell(
      'me',
      <>
        <MeScreen
          name={st.name}
          avatar={st.avatar}
          status={cloud.user ? `Signed in as ${cloud.user.email}` : 'Not signed in · sessions are kept on this device'}
          results={st.results}
          load={load}
          bodyweightKg={st.bodyweightKg}
          onBodyweight={act.setBodyweight}
          onSettings={() => setSettingsOpen(true)}
          onOpenHistory={() => go('/history')}
          onOpenWeek={() => go('/history/week')}
          onOpenExercises={() => go('/history/exercises')}
          onExport={async () => {
            const { exportFileName, toCsv } = await import('@/features/results/csv');
            const url = URL.createObjectURL(new Blob([toCsv(st.results, k => library[k] ?? { name: k, unit: '' })], { type: 'text/csv;charset=utf-8' }));
            const a = Object.assign(document.createElement('a'), { href: url, download: exportFileName() });
            a.click();
            setTimeout(() => URL.revokeObjectURL(url), 1000);
          }}
          onImport={() => setImportOpen(true)}
          onCoach={() => go('/coach')}
          onCreatorPage={cloud.user ? () => go('/me/creator') : undefined}
          publicCount={st.workouts.filter(w => w.public).length}
          lead={!cloud.user && <SignInCard title="Sign in to sync" reasons={['Sessions logged here are kept on this device until you do', 'Same account as the iPhone app: one history on both', 'No password: we email you a 6-digit code']} onSendCode={sendCode} onVerify={async (e, c) => { await verifyCode(e, c); act.setSignedIn(true); }} onGoogle={google ? signInGoogle : undefined} />}
        >
          {cloud.user && (
            <div className="flex items-center justify-between rounded-card border border-line bg-surface px-3 py-2 text-[13px]">
              <span className={st.syncError ? 'text-danger' : 'text-muted'}>{st.syncError ? `Sync error: ${st.syncError}` : st.lastSync ? `Synced ${new Date(st.lastSync).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })} · ${cloud.user.email}` : 'Syncing…'}</span>
              <Button variant="text" size="inline" onClick={cloud.syncNow}>
                Sync now
              </Button>
            </div>
          )}
          {cloud.user && <MyAiCoach onChanged={() => setCoachTick(t => t + 1)} say={say} />}
          {cloud.user && <MyCoaches me={cloud.user.id} about={n => (n.assignmentId ? assigned.find(a => a.id === n.assignmentId)?.workout?.title : undefined)} onLeft={() => (setCoachTick(t => t + 1), say('Coaching ended'))} say={say} />}
          <Button variant="ghost" block onClick={() => setSettingsOpen(true)}>
            Name, avatar and app settings
          </Button>
          <Button variant="ghost" block onClick={() => setTmOpen(true)}>
            Training maxes
          </Button>
          {cloud.user && <SignOutButton onSignOut={out} />}
        </MeScreen>
        <SettingsSheet open={settingsOpen} onOpenChange={setSettingsOpen} name={st.name} avatar={st.avatar} units={st.units} email={cloud.user?.email ?? undefined} volume={volume} onVolume={v => { setVolume(v); setVol(v); }} defaultRest={defaultRest} onDefaultRest={v => { setDefaultRest(v); setRest(getDefaultRest()); }} intent={intent} onIntent={v => { storeIntent(v); setIntentState(v); }} suggest={st.suggestions} onSuggest={act.setSuggestions} equipment={st.equipment} onEquipment={act.setEquipment} onChange={act.setProfile} onInvite={invite} onSignOut={cloud.user ? out : undefined} onDeleteAccount={cloud.user ? async clear => {
            const done = await deleteAccount();
            if (!done.data) return `Could not delete: ${done.error ?? 'try again'}`;
            if (clear) act.clearDevice();
            act.setSignedIn(false);
            return done.account ? 'Account deleted.' : 'Your data is deleted from the server and you are signed out. The sign-in itself could not be removed yet.';
          } : undefined} />
        {tmSheet()}
        <ImportCsvSheet open={importOpen} onOpenChange={setImportOpen} results={st.results} library={library} owner={currentUser()?.id} onImport={p => (act.importSessions(p.sessions, p.newExercises), say(`${p.sessions.length} ${p.sessions.length === 1 ? 'session' : 'sessions'} added to History`))} />
      </>
    );
  }
  // The landing page is the first run only: anyone with sessions on this device goes straight to them, signed in or not.
  if (!st.signedIn && !cloud.user && st.results.length === 0 && sub !== 'search' && !seenLanding) {
    const clips = ['kb_swing', 'db_incline_press', 'sprint', 'lat_raise', 'db_shoulder_press', 'incline_walk'].map(k => ({ clip: EX[k].clip, poster: EX[k].poster, name: EX[k].name }));
    const stills = Object.values(LIB).filter(e => e.poster).slice(0, 28).map(e => e.poster!);
    return (
      <div className="h-dvh">
        <LandingScreen onCoaches={() => go('/coaches')} onGetStarted={() => leaveLanding('/me')} onSignIn={() => leaveLanding('/me')} onBrowse={() => leaveLanding('/discover/search')} workoutCount={cat.ready ? all.length : all.length - IMPORTED.length + __CATALOGUE_COUNTS__.workouts} exerciseCount={Math.max(Object.keys(FULL_LIBRARY).length, __CATALOGUE_COUNTS__.exercises)} clips={clips} stills={stills} demo={<TimerDemo />} />
      </div>
    );
  }
  const initialTab: DiscoverTab = sub === 'search' || sub === 'foryou' ? 'discover' : 'mine';
  const kept = Runner.loadPersisted();
  const saved = kept?.state;
  // A run that cannot be resumed (its workout gone, or left more than six hours) can still be saved.
  const resumable = !!kept && byId.has(kept.state.runsheetId) && Date.now() - kept.savedAt < 6 * 3600 * 1000;
  // Its workout may be a catalogue one that has not arrived yet: say nothing until that is known.
  const keptUnknown = !!kept && catLoading && !byId.has(kept.state.runsheetId);
  const above = (
    <>
      {Runner.keptUnreadable() && (
        <div role="status" className="flex w-full items-center gap-3 rounded-card border border-warn bg-warn-soft px-3 py-2.5 text-left">
          <div className="min-w-0 flex-1">
            <div className="text-[14px] font-bold">Your last session could not be restored</div>
            <div className="text-[12px] text-muted">What this device kept of it could not be read. Sessions in History are not affected.</div>
          </div>
          <Button variant="quiet" size="inline" onClick={() => (Runner.dismissUnreadable(), setLostHidden(n => n + 1))}>
            Hide
          </Button>
        </div>
      )}
      {kept && !resumable && !keptUnknown && Runner.didWork(kept.state) && (
        <div className="flex w-full items-center gap-3 rounded-card border border-brand-line bg-brand-soft px-3 py-2.5 text-left">
          <div className="min-w-0 flex-1">
            <div className="text-[14px] font-bold">{kept.state.title} was left unfinished</div>
            <div className="text-[12px] text-muted">Step {Math.min(kept.state.i + 1, kept.state.slots.length)} of {kept.state.slots.length}, {ago(Date.now() - kept.savedAt)}</div>
          </div>
          <Button variant="quiet" size="inline" onClick={() => { act.addResult(withOrigin(Runner.keptResult(kept, keptSheet(kept.state, lookup)), originOf(Runner.sessionId(kept.state)))); Runner.clearPersisted(); say('Saved to History'); }}>
            Save what I did
          </Button>
          <Button variant="quiet" size="inline" onClick={() => { if (confirm(`Discard the ${kept.state.title} session? What you did in it is not saved.`)) { Runner.clearPersisted(); say('Discarded'); } }}>
            Discard
          </Button>
        </div>
      )}
      {saved && resumable && (
        <div className="flex w-full items-center gap-1 rounded-card border border-brand-line bg-brand-soft pr-1">
          <button type="button" onClick={() => (unlockAudio(), setDrafted(null), setResumeFor(saved.runsheetId), go(`/do/${encodeURIComponent(saved.runsheetId)}`))} className="min-w-0 flex-1 px-3 py-2.5 text-left">
            <div className="truncate text-[14px] font-bold">Open session</div>
            <div className="truncate text-[12px] text-muted">{saved.title} · step {Math.min(saved.i + 1, saved.slots.length)} of {saved.slots.length}, paused</div>
          </button>
          <Button variant="quiet" size="sm" onClick={() => { if (confirm(`Discard the ${saved.title} session? What you did in it is not saved.`)) { Runner.clearPersisted(); say('Discarded'); } }}>
            Discard
          </Button>
        </div>
      )}
    </>
  );
  // An AI coach's workout is your own: show your copy, which has your latest edits.
  const fromCoach = assigned.flatMap(a => {
    const runsheet = (a.ai && st.workouts.find(w => w.id === a.workoutId)) || a.workout;
    return runsheet ? [{ id: a.id, runsheet, coachName: a.coachName, note: a.note, done: !!doneBy(a, st.results), passed: passedOver([a.workoutId], a.createdAt, st.results) }] : [];
  });
  return shell(
    'discover',
    <DiscoverScreen
      key={initialTab}
      initialTab={initialTab}
      workouts={all}
      results={st.results}
      savedIds={st.saved}
      catalogueLoading={catLoading}
      ownIds={withStarter(st.workouts, st.results).map(wid)}
      fromCoach={fromCoach}
      above={above}
      onCreate={() => (setDrafted(null), go('/new'))}
      onOpen={open}
      onStart={(r, origin) => (unlockAudio(), setDrafted(null), setFrom(origin), go(`/do/${encodeURIComponent(wid(r))}`))}
      onOpenProgram={(_, days) => open(days[0], 'search')}
      onOpenCreator={key => go(creatorPath(key))}
    />
  );
}

/**
 * The workout is logged the moment it ends — the countdown running out or Finish — not when its
 * result sheet is saved. Until then it lived only in memory: the persisted run was cleared at done,
 * so a reload or a closed tab on the result sheet lost it. The sheet then edits the logged row.
 */
type RunRouteProps = { runsheet: Runsheet; results: SessionResult[]; intent: Intent; equipment?: Equipment; library: Record<string, LibraryExercise>; /** Where a fresh run was started from; a resumed run reads its own (`run-origin`). */ origin?: SessionOrigin; /** The workout as written when this session runs a "Just this time" change or a version: kept with the run, so a reload does not lose it. */ once?: Runsheet; onLog: (r: SessionResult) => void; onFinish: (r: SessionResult) => void; onExit: () => void };

/**
 * A run kept on the device (a reload, a closed tab) is asked about, not picked up silently: Start
 * and Edit & start mean a new session, and the kept one may be hours old. Resumed, it comes back
 * paused where it was left, so the time away is not workout time. A run of another workout is
 * never written over unasked either (iOS asks too): it can be resumed, saved as it stands, or
 * dropped. The Discover card's Resume (`resume`) has asked already.
 */
type KeptProps = { resume?: boolean; lookup: (id: string) => Runsheet | undefined; onLogKept: (r: SessionResult) => void; onResumeKept: (id: string) => void; /** A resumed run was of a changed workout: the page holds the change again, so it is logged as its version. */ onKeptSheet: (sheet: Runsheet) => void; versionFor: (sheet: Runsheet) => SessionResult['version'] };
const RunRoute = ({ resume, lookup, onLogKept, onResumeKept, onKeptSheet, versionFor, ...props }: RunRouteProps & KeptProps) => {
  const [ask] = useState(() => Runner.keptAsk(Runner.loadPersisted(), props.runsheet.id ?? props.runsheet.title, Date.now()));
  const [from, setFrom] = useState<Runner.RunState | 'fresh' | null>(() => (!ask ? 'fresh' : resume && ask.canResume ? Runner.restore(ask.kept.state, ask.kept.savedAt) : null));
  const resumedSheet = from && from !== 'fresh' && ask?.own ? ask.kept.sheet : undefined;
  useEffect(() => {
    if (resumedSheet) onKeptSheet(resumedSheet);
    // Once, when the kept run is picked up.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [resumedSheet]);
  if (from) return <RunSession {...props} from={from === 'fresh' ? undefined : from} />;
  const { kept, own, canResume, canSave } = ask!;
  const other = own ? undefined : lookup(kept.state.runsheetId);
  const saveWhatWasDone = () => {
    const version = own && kept.sheet ? versionFor(kept.sheet) : undefined;
    const res = withOrigin({ ...Runner.keptResult(kept, own ? (kept.sheet ?? props.runsheet) : keptSheet(kept.state, lookup)), ...(version ? { version } : {}) }, originOf(Runner.sessionId(kept.state)));
    Runner.clearPersisted();
    if (!own) return (onLogKept(res), setFrom('fresh'));
    props.onLog(res);
    props.onFinish(res);
  };
  const where = `left at step ${Math.min(kept.state.i + 1, kept.state.slots.length)} of ${kept.state.slots.length}, ${ago(Date.now() - kept.savedAt)}`;
  return (
    <div className="flex h-dvh flex-col items-center justify-center gap-3 bg-night px-6 text-center text-white">
      <div className="text-[22px] font-extrabold">{own ? 'Pick up where you left off?' : `${kept.state.title} is not finished`}</div>
      <div className="text-[14px] text-white/70">{own ? `${props.runsheet.title} was ${where}.` : `It was ${where}. Starting ${props.runsheet.title} would lose it.`}</div>
      <div className="mt-2 flex w-full max-w-xs flex-col gap-2">
        {own && canResume && (
          <Button block variant="brand" onClick={() => (unlockAudio(), setFrom(Runner.restore(kept.state, kept.savedAt)))}>
            Open session
          </Button>
        )}
        {!own && other && Date.now() - kept.savedAt < 6 * 3600 * 1000 && (
          <Button block variant="brand" onClick={() => onResumeKept(kept.state.runsheetId)}>
            Open {kept.state.title}
          </Button>
        )}
        {canSave && (
          <Button block variant="dark" className="bg-white/10 text-white" onClick={saveWhatWasDone}>
            {own ? 'Save what I did' : `Save it, then start ${props.runsheet.title}`}
          </Button>
        )}
        <Button block variant="dark" className="bg-white/10 text-white" onClick={() => (unlockAudio(), Runner.clearPersisted(), setFrom('fresh'))}>
          {own ? 'Start over' : `Discard it and start ${props.runsheet.title}`}
        </Button>
      </div>
    </div>
  );
};

const RunSession = ({ runsheet, results, intent, equipment, library, origin: startedFrom, once, onLog, onFinish, onExit, from }: RunRouteProps & { from?: Runner.RunState }) => {
  // Open reps (a range, a max) start on what was done last time, set for set.
  const { state, now, act } = useRunner(runsheet, { from, sheet: once, seed: s => Runner.prefillReps(s, (step, round) => lastSets(results, step, runsheet)?.[round]?.reps) });
  // A fresh run keeps its origin beside it on the device; a resumed one reads it back. Writing it
  // again (StrictMode runs this twice) changes nothing.
  const [origin] = useState(() => {
    if (from) return originOf(Runner.sessionId(from));
    rememberOrigin(Runner.sessionId(state), startedFrom);
    return startedFrom;
  });
  // The last session of this workout with times kept, raced on the header. Fixed for the session.
  const [rival] = useState(() => lastTimed(results, lineage(runsheet)));
  const [muted, setMute] = useState(getMuted);
  // Today's targets, read once from the history before this session; the pill follows the timer.
  // Read from the history before this session, and again when the suggestions choice changes (⋯ menu).
  const [before] = useState(results);
  // The suggestions choice comes from the store, not through the route's props: it can change mid-session.
  const suggest = useAppState().suggestions;
  const setSuggest = useActions().setSuggestions;
  const aims = useMemo(() => todayFor(runsheet, before, intent, equipment, suggest), [runsheet, before, intent, equipment, suggest]);
  const [suggestOpen, setSuggestOpen] = useState(false);
  const timerExtras = useMemo(() => ({ onSuggestions: () => setSuggestOpen(true) }), []);
  const atIdx = Runner.current(state)?.kind === 'work' ? state.i : state.i + 1;
  const at = state.slots[atIdx];
  // Which working set this is: warm-ups before it do not count.
  const setNo = at ? state.slots.slice(0, atIdx).filter((sl, j) => sl.kind === 'work' && sl.blockId === at.blockId && sl.step.id === at.step.id && Runner.typeAt(state, j) !== 'warmup').length : 0;
  const goal = at ? timerTarget(aims, { blockId: at.blockId, stepId: at.step.id, round: at.round, type: Runner.typeAt(state, atIdx), set: setNo }, runsheet) : undefined;
  const blockOf = useMemo(() => {
    const m = new Map<string, string>();
    for (const it of runsheet.items) if (it.kind === 'block') for (const st of it.steps) m.set(st.id, it.id);
    return (id: string) => m.get(id);
  }, [runsheet]);
  const pace = useMemo(() => (rival ? paceGhost(Runner.toResult(state, runsheet, state.endedAt ?? state.startedAt), rival, blockOf) : undefined), [rival, state, runsheet, blockOf]);
  const logged = useRef<SessionResult | null>(null);
  const log = (s: Runner.RunState) => {
    if (!logged.current) {
      logged.current = withOrigin({ ...Runner.toResult(s, runsheet, s.endedAt ?? Date.now()), id: Runner.sessionId(s) }, origin);
      onLog(logged.current);
    }
    return logged.current;
  };
  // useRunner clears the persisted run in its own effect at done; this one runs in the same
  // commit, and the store writes localStorage synchronously, so there is no moment with neither.
  useEffect(() => {
    if (state.phase === 'done') log(state);
  });
  // A set that beats a record gets a medal on its row and a short PR pill the moment it is ticked.
  const prevRun = useRef(state);
  const [prs, setPrs] = useState<string[]>([]);
  const [prSay, setPrSay] = useState<string | null>(null);
  useEffect(() => {
    const before = prevRun.current;
    prevRun.current = state;
    if (before === state) return;
    const hit = newRecords(before, state, runsheet, results, Date.now());
    if (!hit.length) return;
    setPrs(p => [...p, ...hit.map(h => h.slotId)]);
    const h = hit[hit.length - 1];
    const ex = library[h.exerciseKey];
    setPrSay(`New record · ${ex?.name ?? h.exerciseKey} ${setLabel(h.set, ex && !measureOf(ex.unit) ? shortUnit(ex.unit) : '')}`.trim());
    try {
      navigator.vibrate?.([30, 50, 30, 50, 140]);
    } catch {
      /* no vibration */
    }
  }, [state, runsheet, results, library]);
  useEffect(() => {
    if (!prSay) return;
    const t = setTimeout(() => setPrSay(null), 2500);
    return () => clearTimeout(t);
  }, [prSay]);
  // A drop is one swipe and Skip sits beside Pause: both can be taken back for five seconds.
  const undo = useUndo('bottom-28 z-10');
  // An undo belongs to the running session: once it is done, or the next block is started, taking
  // the step back would rewind past that.
  const over = state.phase === 'done';
  const clearUndo = undo.clear;
  useEffect(() => {
    if (over) clearUndo();
  }, [over, clearUndo]);
  const startBlock = () => (undo.clear(), act.startBlock());
  const skip = () => {
    const before = state;
    act.skip();
    // A skip that ends the session logs it; that one is not taken back.
    if (Runner.advance(before, Date.now(), { skipped: true }).phase === 'done') return;
    // Skipping the lead-in skips no work: nothing to take back, and no pill over the controls.
    if (before.phase === 'lead' || (before.phase === 'paused' && before.pausedFrom === 'lead')) return;
    undo.offer('Skipped', () => act.restore(before));
  };
  const drop = (stepId: string) => {
    const before = state;
    const step = before.slots.find(sl => sl.step.id === stepId)?.step;
    act.drop(stepId);
    undo.offer(step?.kind === 'exercise' ? `Dropped ${step.exercise.name}` : 'Dropped step', () => act.restore(before));
  };
  const endBlock = () => {
    const before = state;
    act.endBlock();
    if (Runner.endBlock(before, Date.now()).phase === 'done') return;
    undo.offer('Block ended', () => act.restore(before));
  };
  return (
    // A phone-wide column on a larger screen, as every other screen is.
    <div className="h-dvh bg-night">
    <div className="relative mx-auto h-full w-full max-w-[480px]">
      {!over && undo.toast}
      {prSay && (
        <div role="status" className="pointer-events-none fixed inset-x-0 top-24 z-50 flex justify-center px-4">
          <div className="flex items-center gap-2 rounded-full bg-brand px-4 py-2 text-[14px] font-extrabold text-white shadow-lift">
            <Medal className="size-4" /> {prSay}
          </div>
        </div>
      )}
      <SuggestSheet mode="change" open={suggestOpen} onOpenChange={setSuggestOpen} prefs={suggest} onChange={p => (setSuggest(p), setSuggestOpen(false))} />
      <TimerExtrasContext.Provider value={timerExtras}>
      {/* The run lives here, above the screen: if the screen crashes it is put up again and the run carries on. */}
      <Contain retry name="timer screen">
        <TimerScreen runsheet={runsheet} state={state} now={now} onDone={act.done} onSkip={skip} onBack={act.back} onPause={act.pause} onResume={act.resume} onAdjust={act.adjust} onAdjustIncline={act.adjustIncline} onSetReps={act.setReps} onSetAmount={act.setAmount} onDrop={drop} onStartBlock={startBlock} onAdjustStep={act.adjustStep} sets={{ adjust: act.adjustAt, setReps: act.setRepsAt, setAmount: act.setAmountAt, complete: act.completeSet, reopen: act.reopenSet, lastFor: (step, round) => lastSessionSet(results, step, round, runsheet), fill: act.fillSet, setType: act.setTypeAt, add: act.addSet }} onAdjustRest={act.extendRest} lastFor={step => lastSessionSet(results, step, Runner.current(state)?.round ?? 0, runsheet)} onFill={act.fillSet} ghost={pace?.text} goal={goal} muted={muted} onToggleMute={() => { setMuted(!muted); setMute(!muted); }} equipment={equipment} alternativesFor={(step, target) => alternatives(step.exercise.key, target, library, 6, equipment)} onSwap={act.swap} prs={prs} onEndBlock={endBlock} onRoundDone={act.roundDone} onExtraReps={act.setExtraReps} onFinish={() => { const res = log(state.phase === 'done' ? state : Runner.finish(state, Date.now())); Runner.clearPersisted(); onFinish(res); }} onExit={() => (act.discard(), onExit())} />
      </Contain>
      </TimerExtrasContext.Provider>
    </div>
    </div>
  );
};

const PasteSheet = ({ open, onOpenChange, library, onUse }: { open: boolean; onOpenChange: (o: boolean) => void; library: Record<string, LibraryExercise>; onUse: (items: Runsheet['items']) => void }) => {
  const [text, setText] = useState('');
  const [reading, setReading] = useState<number | null>(null);
  const [error, setError] = useState<string | null>(null);
  const parsed = useMemo(() => parsePlan(text, library), [text, library]);
  const pick = async (file: File | undefined) => {
    if (!file) return;
    setError(null);
    setReading(0);
    try {
      const read = await readImport(file, setReading);
      if (!read.trim()) setError(isImage(file) ? 'Could not read any text in that photo. Try a sharper, straight-on shot.' : 'That file is empty.');
      else setText(read);
    } catch {
      setError('Could not read that file.');
    } finally {
      setReading(null);
    }
  };
  return (
    <Sheet open={open} onOpenChange={onOpenChange} title="Import a workout" height="80dvh">
      <p className="text-[13px] text-muted">Upload a photo or screenshot of a workout, or a text file — or type it. One line per block: “kb swings 28 + incline press 20 x8 30/30”, “sprints 14.5 x8, rest 15”.</p>
      <label className={cn('mt-2 flex h-11 cursor-pointer items-center justify-center gap-2 rounded-tile border-2 border-dashed border-brand-line bg-brand-soft text-[14px] font-bold text-brand-ink', reading !== null && 'pointer-events-none opacity-60')}>
        <ImageUp className="size-4" />
        {reading === null ? 'Upload image or text' : `Reading… ${reading}%`}
        <input type="file" accept="image/*,.txt,.md,text/plain" className="hidden" onChange={e => { void pick(e.target.files?.[0]); e.target.value = ''; }} />
      </label>
      {error && <p className="mt-1.5 text-[13px] text-danger">{error}</p>}
      <textarea value={text} onChange={e => setText(e.target.value)} rows={5} className="mt-2 w-full rounded-card border border-line bg-canvas p-3 font-mono text-[14px] outline-none focus:border-hint" placeholder="Paste or type…" />
      {text.trim() && (
        <div className="mt-2 space-y-1 text-[13px]">
          <div className="text-[11px] font-bold tracking-widest text-muted uppercase">Reads as · {parsed.items.length} {parsed.items.length === 1 ? 'item' : 'items'}</div>
          {parsed.items.map((it, i) => (
            <div key={i} className="rounded-control bg-surface px-2 py-1">{it.kind === 'block' ? `${it.name} · ×${it.repeat}${it.mode === 'amrap' ? ' AMRAP' : ''} · ${plural(it.steps.length, 'step')}` : it.kind === 'exercise' ? `${it.exercise.name} · ${forLabel(it)}` : 'rest'}</div>
          ))}
          {parsed.assumptions.map(a => (
            <div key={a} className="text-warn">? {a}</div>
          ))}
          {parsed.unparsed.map(u => (
            <div key={u} className="text-danger">✕ {u}</div>
          ))}
        </div>
      )}
      <Button block className="mt-3" disabled={!parsed.items.length} onClick={() => onUse(parsed.items)}>
        Use this
      </Button>
    </Sheet>
  );
};

/** A creator's page, loaded from the cloud; its workouts open like any other and run as a guest. */
const CreatorRoute = ({ id, onOpen, onShare }: { id: string; onOpen: (r: Runsheet) => void; onShare: () => void }) => {
  const [page, setPage] = useState<{ profile: CreatorProfile | null; workouts: Runsheet[] } | 'failed' | null>(null);
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    let live = true;
    fetchCreator(id).then(p => live && setPage(p ?? { profile: null, workouts: [] })).catch(() => live && setPage('failed'));
    return () => void (live = false);
  }, [id, attempt]);
  if (page === 'failed') return <CreatorScreen profile={null} workouts={[]} onRetry={() => (setPage(null), setAttempt(n => n + 1))} onBack={() => (history.length > 1 ? history.back() : go('/discover'))} onOpen={onOpen} />;
  return <CreatorScreen loading={!page} profile={page?.profile ?? null} workouts={page?.workouts ?? []} onBack={() => (history.length > 1 ? history.back() : go('/discover'))} onOpen={onOpen} onShare={onShare} />;
};

/** A link to something that is not here (deleted, or another device's): what it was, and a way home. */
const Missing = ({ what = 'Workout', home = { label: 'Back to Workouts', path: '/discover' } }: { what?: string; home?: { label: string; path: string } }) => (
  <div className="flex flex-col items-center p-6 text-center">
    <h1 className="text-[18px] font-bold">{what} not found</h1>
    <Button className="mt-4" onClick={() => go(home.path)}>
      {home.label}
    </Button>
  </div>
);
