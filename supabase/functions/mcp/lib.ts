// Pure helpers for the `mcp` function: the snapshot shapes XPENC, PLANR,
// ExoMaps and FITNS hand CONECTR, and the filtering, totals and wording the
// tools answer with.
// No I/O here, so lib_test.ts covers it without a server.
//
// Snapshot formats: docs/superpowers/specs/2026-12-23-ai-mcp-design.md.

export type App = "xpenc" | "planr" | "exomaps" | "fitns";

export type Json = string | number | boolean | null | {
  [key: string]: Json | undefined;
} | Json[];

/** What went wrong, in words for the AI app. */
export class ToolError extends Error {}

// ── XPENC ──────────────────────────────────────────────────────────────────

export interface XAccount {
  id: number;
  name: string;
  type: string;
  balance: number; // minor units
  currency?: string | null;
}
export interface XCategory {
  id: number;
  name: string;
  kind: string;
  parent?: number | null;
}
export interface XTransaction {
  id: number;
  date: string; // YYYY-MM-DD
  type: "expense" | "income" | "transfer" | string;
  amount: number; // minor units, positive
  accountId: number;
  toAccountId?: number | null;
  categoryId?: number | null;
  payee?: string | null;
  note?: string | null;
  tags?: string[];
  currency?: string | null;
}
export interface XOwnBudget {
  id: number;
  name: string;
  amount: number;
  spent: number;
  startDate?: string;
  endDate?: string;
  renewsMonthly: boolean;
  alertLevels?: number[];
  note?: string;
  categories: { categoryId: number; limit?: number; spent: number }[];
}
export interface XpencSnapshot {
  format: "xpenc-ai";
  version: 1;
  updatedAt: number;
  currency: string;
  /** False once the user turned "Let AI apps write" off in XPENC. Missing
   * from an XPENC that can't turn it off: allowed. */
  canSuggest?: boolean;
  /** What AI apps may change, by module: "ask" or "auto". Missing from an
   * XPENC that only takes transactions, reminders and budgets. */
  writes?: Record<string, string>;
  /** The actions XPENC does without asking the user. */
  without?: string[];
  /** This XPENC takes a whole budget with its categories. */
  canDesign?: boolean;
  /** And new categories on their own. */
  canAddCategories?: boolean;
  accounts: XAccount[];
  categories: XCategory[];
  transactions: XTransaction[];
  /** These four are only there while the user shares them. */
  trips?: {
    id: number;
    name: string;
    status: string;
    startDate?: string;
    endDate?: string;
    budget?: number;
    spent: number;
  }[];
  investments?: {
    id: number;
    group: string;
    name: string;
    symbol?: string;
    quantity: number;
    buyPrice: number; // in whole currency, not minor units
    currentPrice: number;
    priceUpdatedAt: string;
    realizedPnl: number;
    closed: boolean;
  }[];
  payees?: {
    name: string;
    paid: number;
    received: number;
    count: number;
    last: string;
  }[];
  stats?: {
    from: string;
    to: string;
    income: number;
    expense: number;
    byCategory: { categoryId: number; spent: number }[];
  }[];
  budgets?: {
    categoryId: number;
    amount: number;
    period: string;
    spent: number;
  }[];
  /** Budgets with a name of their own, such as "2027", apart from the
   * per-category ones above. Missing while the user doesn't share budgets,
   * and from an XPENC too old to take changes to them. */
  ownBudgets?: XOwnBudget[];
  autoRules?: {
    id: number;
    name: string;
    kind: string;
    amount: number;
    frequency: string;
    nextDue: string;
    accountId: number;
    toAccountId?: number | null;
    active: boolean;
  }[];
  loans?: {
    accountId: number;
    name: string;
    outstanding: number;
    emi?: number | null;
    ratePct?: number | null;
    tenureMonths?: number | null;
    startDate?: string | null;
  }[];
  goals?: {
    accountId: number;
    name: string;
    saved: number;
    target: number;
    targetDate?: string | null;
  }[];
  people?: { id: number; name: string; balance: number; due?: string | null }[];
  dues?: {
    key: string;
    kind: string;
    title: string;
    amount?: string;
    direction: string;
    due: string;
  }[];
}

// ── PLANR ──────────────────────────────────────────────────────────────────

export interface PReminder {
  id: number;
  title: string;
  notes?: string | null;
  dueAt?: number | null; // epoch ms
  /** The same by the phone's clock: "2026-12-27T10:00+05:30", or the day
   * alone. Missing from PLANR 0.9. */
  due?: string;
  allDay?: boolean;
  listId?: number | null;
  completed: boolean;
  repeat?: string | null;
  early?: number; // minutes
  rings?: boolean;
  pinned?: boolean;
  /** XPENC owns it. */
  xpenc?: boolean;
}
export interface PAlarm {
  id: number;
  name: string;
  time: string; // "07:00"
  days?: number[]; // 1 = Monday … 7 = Sunday
  date?: string;
  on: boolean;
  groupId?: number;
  next?: string; // "2026-12-28T07:00", by the phone's clock
  skips?: string;
  snooze: number; // minutes, 0 = off
  snoozeTimes: number;
  volume: number;
  sound: string;
  startQuietly: boolean;
  readAloud: boolean;
  vibrate: boolean;
  pattern: string;
  stopBySums: boolean;
  planAfter: boolean;
}
/** A condition or a step of a routine. AI apps read and write the same. */
export interface PPart {
  type: string;
  [field: string]: Json | undefined;
}
export interface PRoutine {
  id: number;
  name: string;
  on?: boolean; // missing: it is run by hand
  running: boolean;
  when: string;
  then: string;
  match: "all" | "any";
  conditions: PPart[];
  steps: PPart[];
  putBack: boolean;
  needs?: string[];
}
export interface PNote {
  id: number;
  title: string;
  body: string;
  updatedAt: number;
  items?: { text: string; done: boolean }[];
  pinned?: boolean;
  /** Only its beginning is here. */
  cut?: boolean;
}
/**
 * What came after PLANR 0.9 is optional. Alarms, routines and names are only
 * there while the user shares them.
 */
export interface PlanrSnapshot {
  format: "planr-ai";
  version: 1;
  updatedAt: number;
  /** What this PLANR can do. Missing from PLANR 0.9. */
  actions?: string[];
  /** What it does without asking the user. */
  without?: string[];
  sees?: { reminders: boolean; alarms: boolean; names: boolean };
  look?: { theme: string; mode: string };
  lists?: { id: number; name: string; colour?: string }[];
  reminders: PReminder[];
  alarms?: PAlarm[];
  alarmGroups?: { id: number; name: string; on: boolean }[];
  routines?: PRoutine[];
  /** What a routine can use on this phone. */
  routineKit?: {
    oneTap?: string[];
    places?: { ready: boolean; why?: string; names?: string[] };
    devices?: { name: string; playsSound: boolean }[];
    devicesWhy?: string;
    networks?: string[];
    /** Those that tell PLANR when they are tapped, through ORBTR. */
    tags?: { ready: boolean; why?: string; names?: string[] };
    /** What ORBTR can do on a computer. */
    computer?: { ready: boolean; why?: string };
  };
  notes?: PNote[];
}

/** A snapshot this version understands, or null. */
export function asXpenc(data: unknown): XpencSnapshot | null {
  const d = data as XpencSnapshot | null;
  if (!d || d.format !== "xpenc-ai" || d.version !== 1) return null;
  if (
    !Array.isArray(d.accounts) || !Array.isArray(d.transactions) ||
    !Array.isArray(d.categories)
  ) return null;
  return d;
}

/** Why AI apps may not suggest anything to XPENC right now, or null. */
export function suggestionsOff(s: XpencSnapshot): string | null {
  if (s.canSuggest !== false) return null;
  // XPENC renamed the switch when it added `writes`.
  const name = s.writes ? "Let AI apps write" : "Suggest entries";
  return `The user turned suggestions off in XPENC, so nothing was queued. They can turn them on in XPENC: Settings → CONECTR → "${name}". Don't try again until they say it's on.`;
}

/** Why AI apps may not change [module] of XPENC, or null. */
export function writeOff(
  s: XpencSnapshot,
  module: string,
  name: string,
): string | null {
  const old = ["transactions", "dues", "budgets"].includes(module);
  if (s.writes ? s.writes[module] : old) return null;
  return s.writes
    ? `The user doesn't let AI apps write ${name} in XPENC, so nothing was queued. They can allow it in XPENC: Settings → CONECTR → ${name} → Write. Don't try again until they say it's on.`
    : `This XPENC can't take ${name} from AI apps yet. The user needs to update it.`;
}

/** What `xpenc_more` says about a part that isn't in the snapshot. */
export function moreOff(s: XpencSnapshot): string {
  return s.writes
    ? "Not shared. The user can turn it on in XPENC: Settings → CONECTR."
    : "This XPENC can't share it yet. The user needs to update it.";
}

export function asPlanr(data: unknown): PlanrSnapshot | null {
  const d = data as PlanrSnapshot | null;
  if (
    !d || d.format !== "planr-ai" || d.version !== 1 ||
    !Array.isArray(d.reminders)
  ) return null;
  return d;
}

// ── ExoMaps ────────────────────────────────────────────────────────────────

export interface EPlace {
  id: string;
  name: string;
  lat: number;
  lon: number;
  list?: string | null;
  note?: string | null;
  address?: string | null;
}
export interface EAlarm {
  id: string;
  label: string;
  lat: number;
  lon: number;
  radiusM: number;
  trigger: "enter" | "leave";
  enabled: boolean;
  repeatDays?: number[]; // 1 = Monday … 7 = Sunday; empty = once
  note?: string | null;
  placeId?: string | null;
}
/** A trip's numbers only: no route, start or destination. */
export interface ETrip {
  id: string;
  start: number; // ms
  end: number; // ms
  mode: string; // Car, Motorbike, Cycle, Walk or Ride
  distanceM: number;
  movingS: number;
  topKmh: number;
  avgKmh: number;
}
/**
 * Saved places and location alarms, and trip stats when the user turned
 * them on in ExoMaps; never live location, routes, sharing or SOS.
 */
export interface ExomapsSnapshot {
  format: "exomaps-ai";
  version: 1;
  updatedAt: number;
  places: EPlace[];
  alarms: EAlarm[];
  trips?: ETrip[];
}

export interface TripFilter {
  fromMs?: number;
  toMs?: number;
  mode?: string;
}

/** Trips in a time range (newest first) with their totals. */
export function summariseTrips(s: ExomapsSnapshot, f: TripFilter = {}) {
  const mode = f.mode?.trim().toLowerCase();
  const trips = (s.trips ?? [])
    .filter((t) => f.fromMs === undefined || t.start >= f.fromMs)
    .filter((t) => f.toMs === undefined || t.start < f.toMs)
    .filter((t) => !mode || t.mode.toLowerCase() === mode)
    .sort((a, b) => b.start - a.start);
  const distanceM = trips.reduce((a, t) => a + t.distanceM, 0);
  const movingS = trips.reduce((a, t) => a + t.movingS, 0);
  return {
    trips: trips.map((t) => ({
      ...t,
      distance: metres(t.distanceM),
      date: new Date(t.start).toISOString().slice(0, 10),
    })),
    totals: {
      count: trips.length,
      distance: metres(distanceM),
      distanceM,
      movingMinutes: Math.round(movingS / 60),
      topKmh: trips.reduce((a, t) => Math.max(a, t.topKmh), 0),
      avgKmh: movingS > 0 ? Math.round(distanceM / movingS * 3.6) : 0,
    },
  };
}

export function asExomaps(data: unknown): ExomapsSnapshot | null {
  const d = data as ExomapsSnapshot | null;
  if (
    !d || d.format !== "exomaps-ai" || d.version !== 1 ||
    !Array.isArray(d.places) || !Array.isArray(d.alarms)
  ) return null;
  return d;
}

/** Great-circle distance in metres. */
export function distanceM(
  aLat: number,
  aLon: number,
  bLat: number,
  bLon: number,
): number {
  const r = (d: number) => d * Math.PI / 180;
  const h = Math.sin(r(bLat - aLat) / 2) ** 2 +
    Math.cos(r(aLat)) * Math.cos(r(bLat)) * Math.sin(r(bLon - aLon) / 2) ** 2;
  return 2 * 6371008.8 * Math.asin(Math.min(1, Math.sqrt(h)));
}

export interface PlaceFilter {
  search?: string;
  list?: string;
  near?: { lat: number; lon: number; radiusM?: number };
}

/** Places matching [f], nearest first when `near` is given, else by name. */
export function filterPlaces(s: ExomapsSnapshot, f: PlaceFilter) {
  const q = f.search?.trim().toLowerCase();
  const list = f.list?.trim().toLowerCase();
  const out = s.places
    .filter((p) =>
      !q ||
      `${p.name} ${p.note ?? ""} ${p.address ?? ""}`.toLowerCase().includes(q)
    )
    .filter((p) => !list || (p.list ?? "").toLowerCase() === list)
    .map((p) => ({
      ...p,
      ...(f.near &&
        {
          distanceM: Math.round(
            distanceM(f.near.lat, f.near.lon, p.lat, p.lon),
          ),
        }),
    }))
    .filter((p) => !f.near?.radiusM || (p.distanceM ?? 0) <= f.near.radiusM);
  return f.near
    ? out.sort((a, b) => (a.distanceM ?? 0) - (b.distanceM ?? 0))
    : out.sort((a, b) => a.name.localeCompare(b.name));
}

const WEEKDAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];

/** "Once", "Weekdays", "Mon, Fri". */
export function describeDays(days: number[] = []): string {
  const d = [...new Set(days)].filter((x) => x >= 1 && x <= 7).sort();
  if (!d.length) return "Once";
  if (d.length === 7) return "Every day";
  if (d.join() === "1,2,3,4,5") return "Weekdays";
  if (d.join() === "6,7") return "Weekends";
  return d.map((x) => WEEKDAYS[x - 1]).join(", ");
}

/** "1.5 km" / "500 m". */
export function metres(m: number): string {
  return m < 1000
    ? `${Math.round(m)} m`
    : `${(m / 1000).toFixed(1).replace(/\.0$/, "")} km`;
}

// ── FITNS ──────────────────────────────────────────────────────────────────

/** One day in numbers. A 0 means nothing was logged, not that it was nothing. */
export interface FDay {
  date: string;
  steps: number;
  kcal: number;
  proteinG: number;
  waterMl: number;
  sleepMinutes?: number; // the night that ended that day
}
export interface FFood {
  date: string;
  meal: string; // breakfast, lunch, dinner or snacks
  name: string;
  serving?: string | null;
  servings?: number | null;
  kcal: number;
  proteinG: number;
  carbsG: number;
  fatG: number;
}
export interface FGoals {
  kcal?: number | null;
  proteinG?: number | null;
  carbsG?: number | null;
  fatG?: number | null;
  waterMl?: number | null;
  steps?: number | null;
  trainingDaysPerWeek?: number | null;
  weight?: string | null; // lose, maintain or gain
  targetWeightKg?: number | null;
  diet?: string | null;
}
/**
 * Goals, the last 30 days in numbers, two weeks of food, and recent training
 * and weight; never photos, period dates, notes or where anybody went.
 */
export interface FitnsSnapshot {
  format: "fitns-ai";
  version: 1;
  updatedAt: number;
  goals: FGoals;
  days: FDay[]; // newest first; the first is the day it was built
  foodLog: FFood[];
  workouts?: {
    date: string;
    name: string;
    minutes: number;
    exercises: number;
    sets: number;
    volumeKg?: number | null;
  }[];
  activities?: {
    date: string;
    kind: string;
    minutes: number;
    kcal: number;
    distanceM?: number | null;
  }[];
  /** Walks and rides from ExoMaps: numbers only, no route. */
  trips?: {
    date: string;
    kind: string;
    distanceM: number;
    movingS: number;
    topKmh: number;
  }[];
  weights?: { date: string; kg: number }[];
  routines?: { name: string; exercises: string[] }[];
  /** Every exercise FITNS knows, by the name a routine must use. */
  exercises?: string[];
}

export function asFitns(data: unknown): FitnsSnapshot | null {
  const d = data as FitnsSnapshot | null;
  if (
    !d || d.format !== "fitns-ai" || d.version !== 1 ||
    typeof d.goals !== "object" || d.goals === null ||
    !Array.isArray(d.days) || !Array.isArray(d.foodLog)
  ) return null;
  return d;
}

export interface DayRange {
  from?: string;
  to?: string;
}
const inRange = (date: string, r: DayRange) =>
  (!r.from || date >= r.from) && (!r.to || date <= r.to);

/** The mean of [values] over the days that have one, or null. */
function mean(values: (number | undefined)[]): number | null {
  const known = values.filter((v): v is number => !!v);
  if (!known.length) return null;
  return Math.round(known.reduce((a, b) => a + b, 0) / known.length);
}

/**
 * Days in a range, newest first, with the average of each number over the
 * days that have one. The day the snapshot was built isn't over yet, so it
 * doesn't count toward the averages.
 */
export function summariseDays(s: FitnsSnapshot, r: DayRange = {}) {
  const days = s.days.filter((d) => inRange(d.date, r));
  const over = days.filter((d) => d.date !== s.days[0]?.date);
  return {
    days,
    averages: {
      steps: mean(over.map((d) => d.steps)),
      kcal: mean(over.map((d) => d.kcal)),
      proteinG: mean(over.map((d) => d.proteinG)),
      waterMl: mean(over.map((d) => d.waterMl)),
      sleepMinutes: mean(over.map((d) => d.sleepMinutes)),
    },
  };
}

export interface FoodFilter extends DayRange {
  meal?: string;
  search?: string;
}

/** Foods matching [f], as logged, with what each day of them adds up to. */
export function summariseFood(s: FitnsSnapshot, f: FoodFilter = {}) {
  const q = f.search?.trim().toLowerCase();
  const foods = s.foodLog.filter((x) =>
    inRange(x.date, f) && (!f.meal || x.meal === f.meal) &&
    (!q || x.name.toLowerCase().includes(q))
  );
  const days = new Map<
    string,
    { kcal: number; proteinG: number; carbsG: number; fatG: number }
  >();
  for (const x of foods) {
    const d = days.get(x.date) ?? { kcal: 0, proteinG: 0, carbsG: 0, fatG: 0 };
    d.kcal += x.kcal;
    d.proteinG += x.proteinG;
    d.carbsG += x.carbsG;
    d.fatG += x.fatG;
    days.set(x.date, d);
  }
  const g = (n: number) => Math.round(n * 10) / 10;
  return {
    foods,
    perDay: [...days.entries()]
      .sort(([a], [b]) => b.localeCompare(a))
      .map(([date, d]) => ({
        date,
        kcal: d.kcal,
        proteinG: g(d.proteinG),
        carbsG: g(d.carbsG),
        fatG: g(d.fatG),
      })),
  };
}

/**
 * Checks the day a food is for; the reason, or null. FITNS logs up to a week
 * back. This clock is UTC, so a day either side of that is left to FITNS.
 */
export function checkFoodDay(
  date: string | undefined,
  nowMs: number,
): string | null {
  if (date === undefined) return null;
  if (!isDay(date)) return `date must be YYYY-MM-DD, got "${date}"`;
  const ago = Math.floor(nowMs / 86400000) -
    Date.parse(`${date}T00:00:00Z`) / 86400000;
  if (ago < -1) return "that day hasn't happened yet";
  if (ago > 8) return "FITNS only takes food from the last 7 days";
  return null;
}

const words = (name: string) => name.toLowerCase().match(/[a-z0-9]+/g) ?? [];

/**
 * Exercises of a proposed routine that FITNS doesn't know, each with the
 * closest names it does. FITNS matches the whole name, in any case, and
 * leaves out what it can't match.
 */
export function unknownExercises(
  s: FitnsSnapshot,
  names: string[],
): { name: string; didYouMean: string[] }[] {
  const all = s.exercises ?? [];
  if (!all.length) return []; // Nothing to check against; FITNS will.
  const known = new Set(all.map((n) => n.trim().toLowerCase()));
  return names
    .filter((n) => !known.has(n.trim().toLowerCase()))
    .map((name) => {
      const want = new Set(words(name));
      const close = all
        .map((n) => {
          const has = words(n);
          const shared = has.filter((w) => want.has(w)).length;
          return { n, score: shared / Math.max(has.length, want.size) };
        })
        .filter((c) => c.score > 0)
        .sort((a, b) => b.score - a.score);
      return { name, didYouMean: close.slice(0, 4).map((c) => c.n) };
    });
}

/** The line the phone shows for a proposed food: "Add ice cream (1 cup),
 * 207 kcal, to lunch on 20 Dec". */
export function foodSummary(p: {
  name: string;
  kcal: number;
  serving?: string;
  meal?: string;
  date?: string;
}): string {
  const what = `Add ${p.name}${p.serving ? ` (${p.serving})` : ""}, ${
    Math.round(p.kcal)
  } kcal`;
  const where = p.meal ? `, to ${p.meal}` : "";
  return `${what}${where}${p.date ? ` on ${shortDay(p.date)}` : ""}`;
}

/** The activities FITNS can log, by its own names for them. */
export const ACTIVITY_KINDS = [
  "running",
  "walking",
  "cycling",
  "swimming",
  "skipping",
  "hiit",
  "sports",
  "badminton",
  "dancing",
  "hiking",
  "yoga",
  "freestyle",
  "breathing",
  "other",
] as const;

// ── Money and dates ────────────────────────────────────────────────────────

/** "₹1,250.50" from 125050 paise. Whole amounts drop the ".00". */
export function money(minor: number, currency = "INR"): string {
  const value = minor / 100;
  try {
    return new Intl.NumberFormat(currency === "INR" ? "en-IN" : "en-US", {
      style: "currency",
      currency,
      minimumFractionDigits: Number.isInteger(value) ? 0 : 2,
      maximumFractionDigits: 2,
    }).format(value);
  } catch {
    return `${currency} ${value.toFixed(2)}`;
  }
}

/** "3 hours ago", "2 days ago" — how old a snapshot is. */
export function age(thenMs: number, nowMs: number): string {
  const mins = Math.max(0, Math.floor((nowMs - thenMs) / 60000));
  if (mins < 1) return "just now";
  if (mins < 60) return `${mins} min ago`;
  const hours = Math.round(mins / 60);
  if (hours < 48) return `${hours} hour${hours === 1 ? "" : "s"} ago`;
  return `${Math.round(hours / 24)} days ago`;
}

const DAY = /^\d{4}-\d{2}-\d{2}$/;
export function isDay(s: string): boolean {
  if (!DAY.test(s)) return false;
  const d = new Date(`${s}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === s;
}

// ── Transactions ───────────────────────────────────────────────────────────

export interface TxFilter {
  from?: string;
  to?: string;
  type?: string;
  accountId?: number;
  categoryId?: number;
  search?: string;
  minAmount?: number;
  maxAmount?: number;
}

export function filterTransactions(
  s: XpencSnapshot,
  f: TxFilter,
): XTransaction[] {
  const cats = new Map(s.categories.map((c) => [c.id, c]));
  // A parent category also matches its sub-categories.
  const inCategory = (id: number | null | undefined): boolean => {
    let c = id == null ? undefined : cats.get(id);
    for (let hops = 0; c && hops < 5; hops++) {
      if (c.id === f.categoryId) return true;
      c = c.parent == null ? undefined : cats.get(c.parent);
    }
    return false;
  };
  const q = f.search?.trim().toLowerCase();
  return s.transactions.filter((t) => {
    if (f.from && t.date < f.from) return false;
    if (f.to && t.date > f.to) return false;
    if (f.type && t.type !== f.type) return false;
    if (
      f.accountId != null && t.accountId !== f.accountId &&
      t.toAccountId !== f.accountId
    ) return false;
    if (f.categoryId != null && !inCategory(t.categoryId)) return false;
    if (f.minAmount != null && t.amount < f.minAmount) return false;
    if (f.maxAmount != null && t.amount > f.maxAmount) return false;
    if (q) {
      const cat = t.categoryId == null
        ? ""
        : cats.get(t.categoryId)?.name ?? "";
      const hay = [t.payee, t.note, cat, ...(t.tags ?? [])].join(" ")
        .toLowerCase();
      if (!hay.includes(q)) return false;
    }
    return true;
  });
}

/** A transaction as the AI reads it: names instead of ids, money as text. */
export function describeTransaction(s: XpencSnapshot, t: XTransaction) {
  const acc = new Map(s.accounts.map((a) => [a.id, a.name]));
  const cat = new Map(s.categories.map((c) => [c.id, c.name]));
  const currency = t.currency ?? s.currency;
  return {
    id: t.id,
    date: t.date,
    type: t.type,
    amount: money(t.amount, currency),
    amountMinor: t.amount,
    account: acc.get(t.accountId) ?? `#${t.accountId}`,
    ...(t.toAccountId != null
      ? { toAccount: acc.get(t.toAccountId) ?? `#${t.toAccountId}` }
      : {}),
    ...(t.categoryId != null
      ? { category: cat.get(t.categoryId) ?? `#${t.categoryId}` }
      : {}),
    ...(t.payee ? { payee: t.payee } : {}),
    ...(t.note ? { note: t.note } : {}),
    ...(t.tags?.length ? { tags: t.tags } : {}),
  };
}

export type GroupBy = "category" | "month" | "account" | "payee" | "day";

/** Totals over [txs], largest first. Transfers never count as spending. */
export function totals(s: XpencSnapshot, txs: XTransaction[], by: GroupBy) {
  const acc = new Map(s.accounts.map((a) => [a.id, a.name]));
  const cat = new Map(s.categories.map((c) => [c.id, c.name]));
  const groups = new Map<string, { total: number; count: number }>();
  for (const t of txs) {
    if (t.type === "transfer") continue;
    const key = by === "category"
      ? (t.categoryId == null
        ? "Uncategorised"
        : cat.get(t.categoryId) ?? `#${t.categoryId}`)
      : by === "month"
      ? t.date.slice(0, 7)
      : by === "day"
      ? t.date
      : by === "account"
      ? acc.get(t.accountId) ?? `#${t.accountId}`
      : (t.payee?.trim() || "No payee");
    const g = groups.get(key) ?? { total: 0, count: 0 };
    g.total += t.amount;
    g.count++;
    groups.set(key, g);
  }
  const rows = [...groups.entries()].map(([name, g]) => ({
    name,
    totalMinor: g.total,
    count: g.count,
  }));
  // Months and days read best in order; everything else biggest first.
  rows.sort((
    a,
    b,
  ) => (by === "month" || by === "day"
    ? a.name.localeCompare(b.name)
    : b.totalMinor - a.totalMinor)
  );
  const grand = rows.reduce((n, r) => n + r.totalMinor, 0);
  return {
    total: money(grand, s.currency),
    totalMinor: grand,
    groups: rows.map((r) => ({
      name: r.name,
      total: money(r.totalMinor, s.currency),
      totalMinor: r.totalMinor,
      count: r.count,
      share: grand ? `${Math.round((r.totalMinor / grand) * 100)}%` : "0%",
    })),
  };
}

// ── PLANR ──────────────────────────────────────────────────────────────────

export interface ReminderFilter {
  status?: "open" | "done" | "all";
  from?: string; // YYYY-MM-DD
  to?: string;
  search?: string;
  listId?: number;
}

/** The day it is due: by the phone's clock, or in UTC if PLANR is 0.9. */
function dueDay(r: PReminder): string | null {
  return r.due?.slice(0, 10) ??
    (r.dueAt == null ? null : new Date(r.dueAt).toISOString().slice(0, 10));
}

export function filterReminders(
  s: PlanrSnapshot,
  f: ReminderFilter,
): PReminder[] {
  const q = f.search?.trim().toLowerCase();
  const status = f.status ?? "open";
  return s.reminders
    .filter((r) => {
      if (status === "open" && r.completed) return false;
      if (status === "done" && !r.completed) return false;
      if (f.listId != null && r.listId !== f.listId) return false;
      const day = dueDay(r);
      if (f.from && (!day || day < f.from)) return false;
      if (f.to && (!day || day > f.to)) return false;
      if (q && !`${r.title} ${r.notes ?? ""}`.toLowerCase().includes(q)) {
        return false;
      }
      return true;
    })
    // Dated ones first, soonest first; undated after.
    .sort((a, b) => (a.dueAt ?? Infinity) - (b.dueAt ?? Infinity));
}

// ── Requests ───────────────────────────────────────────────────────────────

const SHORT = new Intl.DateTimeFormat("en-IN", {
  day: "numeric",
  month: "short",
  timeZone: "UTC",
});

/** "20 Dec" for a YYYY-MM-DD day. */
export function shortDay(day: string): string {
  return SHORT.format(new Date(`${day}T00:00:00Z`));
}

/** The line the phone shows for a proposed XPENC transaction. */
export function transactionSummary(
  s: XpencSnapshot,
  p: {
    type: string;
    amount: number;
    date: string;
    accountId: number;
    toAccountId?: number;
    categoryId?: number;
    payee?: string;
  },
): string {
  const acc = new Map(s.accounts.map((a) => [a.id, a.name]));
  const cat = new Map(s.categories.map((c) => [c.id, c.name]));
  // XPENC saves the amount in the account's own currency, so say it in that.
  const currency = s.accounts.find((a) => a.id === p.accountId)?.currency ??
    s.currency;
  const amount = money(p.amount, currency);
  const from = acc.get(p.accountId) ?? `account #${p.accountId}`;
  if (p.type === "transfer") {
    return `Transfer ${amount} from ${from} to ${
      acc.get(p.toAccountId!) ?? `account #${p.toAccountId}`
    } on ${shortDay(p.date)}`;
  }
  const at = p.payee ? ` at ${p.payee}` : "";
  const into = p.categoryId != null
    ? ` → ${cat.get(p.categoryId) ?? `#${p.categoryId}`}`
    : "";
  return `Add ${p.type} ${amount}${at} on ${shortDay(p.date)}, ${from}${into}`;
}

/** Checks a proposed PLANR list against the snapshot; the reason, or null.
 * PLANR would otherwise quietly drop a list it doesn't have. */
export function checkPlanrList(
  s: PlanrSnapshot,
  listId: number | undefined,
): string | null {
  if (listId == null) return null;
  return (s.lists ?? []).some((l) => l.id === listId)
    ? null
    : `no PLANR list with id ${listId} — call planr_reminders for the lists, or leave listId out`;
}

/** Checks a proposed transaction against the snapshot; the reason, or null. */
export function checkTransaction(
  s: XpencSnapshot,
  p: {
    type: string;
    amount: number;
    date: string;
    accountId: number;
    toAccountId?: number;
    categoryId?: number;
  },
): string | null {
  const accounts = new Set(s.accounts.map((a) => a.id));
  if (!isDay(p.date)) return `date must be YYYY-MM-DD, got "${p.date}"`;
  if (!accounts.has(p.accountId)) {
    return `no account with id ${p.accountId} — call xpenc_accounts for the ids`;
  }
  if (p.type === "transfer") {
    if (p.toAccountId == null) return "a transfer needs toAccountId";
    if (!accounts.has(p.toAccountId)) {
      return `no account with id ${p.toAccountId}`;
    }
    if (p.toAccountId === p.accountId) {
      return "a transfer needs two different accounts";
    }
  } else if (p.categoryId != null) {
    const c = s.categories.find((c) => c.id === p.categoryId);
    if (!c) {
      return `no category with id ${p.categoryId} — call xpenc_accounts for the categories`;
    }
    if (c.kind !== p.type) {
      return `category "${c.name}" is for ${c.kind}, not ${p.type}`;
    }
  }
  return null;
}

// ── Budgets ────────────────────────────────────────────────────────────────

/** Why budget changes can't be suggested to this XPENC, or null. */
export function budgetsOff(s: XpencSnapshot): string | null {
  return s.ownBudgets
    ? null
    : "This XPENC doesn't share budgets, so nothing was queued. The user can turn Budgets on in XPENC: Settings → CONECTR. If it's on already, XPENC needs an update.";
}

/** A change to one of the user's own budgets, or a new one without `id`. */
export interface BudgetChange {
  id?: number;
  name?: string;
  amount?: number;
  categories?: { categoryId: number; limit?: number }[];
  removeCategoryIds?: number[];
  startDate?: string;
  endDate?: string;
  everyMonth?: boolean;
  renewsMonthly?: boolean;
  alertLevels?: number[];
  note?: string;
}

/** Why a category can't have a budget, or null. */
export function checkBudgetCategory(
  s: XpencSnapshot,
  id: number,
): string | null {
  const c = s.categories.find((c) => c.id === id);
  if (!c) {
    return `no category with id ${id} — call xpenc_accounts for the categories`;
  }
  return c.kind === "expense"
    ? null
    : `category "${c.name}" is for ${c.kind}; budgets only count expenses`;
}

/** What's wrong with a proposed budget change, or null. */
export function checkBudget(s: XpencSnapshot, p: BudgetChange): string | null {
  const old = s.ownBudgets?.find((b) => b.id === p.id);
  if (p.id != null && !old) {
    return `no budget with id ${p.id} — call xpenc_plans for the ids`;
  }
  if (p.id == null && !p.name?.trim()) return "a new budget needs a name";
  if (old && Object.keys(p).every((k) => k === "id")) {
    return "say what to change";
  }
  for (const c of p.categories ?? []) {
    // One it already has may be archived, and so not in the list.
    if (old?.categories.some((o) => o.categoryId === c.categoryId)) continue;
    const bad = checkBudgetCategory(s, c.categoryId);
    if (bad) return bad;
  }
  const limits = new Map(old?.categories.map((c) => [c.categoryId, c.limit]));
  const wasSum = !!old && old.categories.length > 0 &&
    old.categories.every((c) => c.limit != null) &&
    old.categories.reduce((a, c) => a + c.limit!, 0) === old.amount;
  for (const id of p.removeCategoryIds ?? []) {
    if (!limits.delete(id)) return `category ${id} isn't in that budget`;
  }
  for (const c of p.categories ?? []) {
    limits.set(c.categoryId, c.limit ?? limits.get(c.categoryId));
  }
  if (!limits.size) return "a budget needs at least one category";
  // XPENC counts a sub-category in its main one, and would drop it here.
  for (const id of limits.keys()) {
    const c = s.categories.find((c) => c.id === id);
    if (c?.parent == null || !limits.has(c.parent)) continue;
    const main = s.categories.find((m) => m.id === c.parent);
    return `"${c.name}" already counts in "${
      main?.name ?? `#${c.parent}`
    }", which is in this budget too — list one of them`;
  }
  const total = p.amount ?? (old && !wasSum ? old.amount : undefined);
  const all = [...limits.values()];
  if (total == null && all.some((l) => l == null)) {
    return "give every category a limitMinor, or set totalMinor";
  }
  const sum = all.reduce<number>((a, l) => a + (l ?? 0), 0);
  if (total != null && sum > total) {
    return `the category limits add up to ${
      money(sum, s.currency)
    }, more than the total ${money(total, s.currency)}`;
  }
  if ((p.startDate == null) !== (p.endDate == null)) {
    return "give both startDate and endDate";
  }
  if (p.startDate != null) {
    if (p.everyMonth) return "either dates or everyMonth, not both";
    if (!isDay(p.startDate) || !isDay(p.endDate!)) {
      return "startDate and endDate must be YYYY-MM-DD";
    }
    if (p.endDate! < p.startDate) return "endDate is before startDate";
  }
  return null;
}

/** The line the phone shows for it; the details are under it there. */
export function budgetSummary(s: XpencSnapshot, p: BudgetChange): string {
  const old = s.ownBudgets?.find((b) => b.id === p.id);
  if (!old) {
    const n = p.categories?.length ?? 0;
    return `New budget "${p.name!.trim()}" for ${n} ${
      n === 1 ? "category" : "categories"
    }`;
  }
  return `Change the budget "${old.name}"`;
}
