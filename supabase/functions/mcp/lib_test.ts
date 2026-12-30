// deno test supabase/functions/mcp/lib_test.ts
import { assertEquals, assertMatch } from "jsr:@std/assert@1";
import {
  age,
  asExomaps,
  asFitns,
  asPlanr,
  asXpenc,
  budgetsOff,
  budgetSummary,
  checkBudget,
  checkFoodDay,
  checkPlanrList,
  checkTransaction,
  describeDays,
  distanceM,
  type ExomapsSnapshot,
  filterPlaces,
  filterReminders,
  filterTransactions,
  type FitnsSnapshot,
  foodSummary,
  isDay,
  metres,
  money,
  moreOff,
  type PlanrSnapshot,
  suggestionsOff,
  summariseDays,
  summariseFood,
  summariseTrips,
  totals,
  transactionSummary,
  unknownExercises,
  type XpencSnapshot,
} from "./lib.ts";

const x: XpencSnapshot = {
  format: "xpenc-ai",
  version: 1,
  updatedAt: 0,
  currency: "INR",
  accounts: [
    { id: 1, name: "HDFC", type: "bank", balance: 1250050 },
    { id: 2, name: "Cash", type: "cash", balance: 20000 },
  ],
  categories: [
    { id: 3, name: "Food", kind: "expense" },
    { id: 4, name: "Delivery", kind: "expense", parent: 3 },
    { id: 5, name: "Salary", kind: "income" },
  ],
  transactions: [
    {
      id: 10,
      date: "2026-12-20",
      type: "expense",
      amount: 45000,
      accountId: 1,
      categoryId: 4,
      payee: "Zomato",
      tags: ["work"],
    },
    {
      id: 11,
      date: "2026-12-02",
      type: "expense",
      amount: 30000,
      accountId: 2,
      categoryId: 3,
      payee: "Cafe",
    },
    {
      id: 12,
      date: "2026-11-30",
      type: "income",
      amount: 9000000,
      accountId: 1,
      categoryId: 5,
    },
    {
      id: 13,
      date: "2026-12-05",
      type: "transfer",
      amount: 100000,
      accountId: 1,
      toAccountId: 2,
    },
  ],
};

Deno.test("money: rupees in Indian grouping, paise only when present", () => {
  assertEquals(money(1250050), "₹12,500.50");
  assertEquals(money(9000000), "₹90,000");
  assertEquals(money(64900, "USD"), "$649");
});

Deno.test("age reads like a person would say it", () => {
  const now = Date.UTC(2026, 11, 23, 12);
  assertEquals(age(now - 30_000, now), "just now");
  assertEquals(age(now - 3 * 3600_000, now), "3 hours ago");
  assertEquals(age(now - 3 * 86400_000, now), "3 days ago");
});

Deno.test("isDay accepts real days only", () => {
  assertEquals(isDay("2026-12-23"), true);
  assertEquals(isDay("2026-02-30"), false);
  assertEquals(isDay("23-12-2026"), false);
});

Deno.test("snapshots of other formats are refused", () => {
  assertEquals(asXpenc({ format: "xpenc-dues", version: 1 }), null);
  assertEquals(asXpenc(x)?.currency, "INR");
  assertEquals(
    asPlanr({ format: "planr-ai", version: 2, reminders: [] }),
    null,
  );
});

Deno.test("filters: range, a parent category takes its children, search hits payee/category/tags", () => {
  const ids = (f: Parameters<typeof filterTransactions>[1]) =>
    filterTransactions(x, f).map((t) => t.id);
  assertEquals(ids({ from: "2026-12-01", to: "2026-12-31", type: "expense" }), [
    10,
    11,
  ]);
  assertEquals(ids({ categoryId: 3 }), [10, 11]);
  assertEquals(ids({ search: "zomato" }), [10]);
  assertEquals(ids({ search: "delivery" }), [10]);
  assertEquals(ids({ search: "WORK" }), [10]);
  assertEquals(ids({ accountId: 2 }), [11, 13]); // a transfer into Cash counts for Cash
  assertEquals(ids({ minAmount: 40000, type: "expense" }), [10]);
});

Deno.test("totals skip transfers; months in order, the rest biggest first", () => {
  const byCat = totals(
    x,
    x.transactions.filter((t) => t.type === "expense"),
    "category",
  );
  assertEquals(byCat.groups.map((g) => [g.name, g.totalMinor, g.share]), [[
    "Delivery",
    45000,
    "60%",
  ], ["Food", 30000, "40%"]]);
  assertEquals(byCat.total, "₹750");
  const byMonth = totals(x, x.transactions, "month");
  assertEquals(byMonth.groups.map((g) => g.name), ["2026-11", "2026-12"]);
});

Deno.test("proposed transactions are checked against the snapshot", () => {
  const ok = {
    type: "expense",
    amount: 45000,
    date: "2026-12-20",
    accountId: 1,
    categoryId: 3,
  };
  assertEquals(checkTransaction(x, ok), null);
  assertMatch(
    checkTransaction(x, { ...ok, accountId: 99 })!,
    /no account with id 99/,
  );
  assertMatch(
    checkTransaction(x, { ...ok, categoryId: 5 })!,
    /for income, not expense/,
  );
  assertMatch(
    checkTransaction(x, { ...ok, date: "20/12/2026" })!,
    /YYYY-MM-DD/,
  );
  assertMatch(
    checkTransaction(x, {
      type: "transfer",
      amount: 1,
      date: "2026-12-20",
      accountId: 1,
    })!,
    /needs toAccountId/,
  );
  assertMatch(
    checkTransaction(x, {
      type: "transfer",
      amount: 1,
      date: "2026-12-20",
      accountId: 1,
      toAccountId: 1,
    })!,
    /two different/,
  );
});

Deno.test("budget changes are checked against the snapshot", () => {
  const s: XpencSnapshot = {
    ...x,
    ownBudgets: [{
      id: 1,
      name: "2027",
      amount: 50000,
      spent: 0,
      renewsMonthly: true,
      categories: [{ categoryId: 3, limit: 50000, spent: 0 }],
    }],
  };
  assertMatch(budgetsOff(x)!, /Budgets/);
  assertEquals(budgetsOff(s), null);
  const add = { name: "Trip", categories: [{ categoryId: 3, limit: 100 }] };
  assertEquals(checkBudget(s, add), null);
  assertEquals(budgetSummary(s, add), 'New budget "Trip" for 1 category');
  assertMatch(checkBudget(s, { ...add, name: undefined })!, /needs a name/);
  assertMatch(checkBudget(s, { name: "Trip" })!, /at least one category/);
  assertMatch(
    checkBudget(s, { name: "Trip", categories: [{ categoryId: 3 }] })!,
    /limitMinor/,
  );
  assertMatch(
    checkBudget(s, {
      name: "Trip",
      categories: [{ categoryId: 5, limit: 1 }],
    })!,
    /only count expenses/,
  );
  assertMatch(checkBudget(s, { ...add, amount: 50 })!, /more than the total/);
  assertMatch(checkBudget(s, { ...add, startDate: "2027-01-01" })!, /both/);
  // A total that was the sum follows the limits.
  assertEquals(
    checkBudget(s, { id: 1, categories: [{ categoryId: 3, limit: 90000 }] }),
    null,
  );
  assertMatch(checkBudget(s, { id: 9, name: "x" })!, /no budget with id 9/);
  // XPENC counts a sub-category in its main one, and would drop its limit.
  const sub = { categoryId: 4, limit: 50 };
  assertMatch(
    checkBudget(s, { ...add, categories: [...add.categories, sub] })!,
    /"Delivery" already counts in "Food"/,
  );
  assertMatch(
    checkBudget(s, { id: 1, categories: [sub] })!,
    /"Delivery" already counts in "Food"/,
  );
  assertEquals(
    checkBudget(s, { id: 1, removeCategoryIds: [3], categories: [sub] }),
    null,
  );
  assertMatch(checkBudget(s, { id: 1 })!, /what to change/);
  assertMatch(
    checkBudget(s, { id: 1, removeCategoryIds: [3] })!,
    /at least one category/,
  );
});

Deno.test("the summary line the phone shows", () => {
  assertEquals(
    transactionSummary(x, {
      type: "expense",
      amount: 45000,
      date: "2026-12-20",
      accountId: 1,
      categoryId: 3,
      payee: "Zomato",
    }),
    "Add expense ₹450 at Zomato on 20 Dec, HDFC → Food",
  );
  assertEquals(
    transactionSummary(x, {
      type: "transfer",
      amount: 100000,
      date: "2026-12-05",
      accountId: 1,
      toAccountId: 2,
    }),
    "Transfer ₹1,000 from HDFC to Cash on 5 Dec",
  );
});

Deno.test("the summary says the account's own currency", () => {
  const usd = {
    ...x,
    accounts: [...x.accounts, {
      id: 9,
      name: "Wise USD",
      type: "bank",
      balance: 0,
      currency: "USD",
    }],
  };
  assertEquals(
    transactionSummary(usd, {
      type: "expense",
      amount: 1250,
      date: "2026-12-20",
      accountId: 9,
    }),
    "Add expense $12.50 on 20 Dec, Wise USD",
  );
});

Deno.test("a proposed PLANR list must be one PLANR has", () => {
  const p: PlanrSnapshot = {
    format: "planr-ai",
    version: 1,
    updatedAt: 0,
    lists: [{ id: 1, name: "XPENC" }],
    reminders: [],
  };
  assertEquals(checkPlanrList(p, undefined), null);
  assertEquals(checkPlanrList(p, 1), null);
  assertMatch(checkPlanrList(p, 7) ?? "", /no PLANR list with id 7/);
  assertMatch(
    checkPlanrList({ ...p, lists: undefined }, 1) ?? "",
    /no PLANR list/,
  );
});

Deno.test("reminders: open by default, dated soonest first, undated last", () => {
  const day = 24 * 3600_000;
  const p: PlanrSnapshot = {
    format: "planr-ai",
    version: 1,
    updatedAt: 0,
    reminders: [
      { id: 1, title: "Later", dueAt: 3 * day, completed: false },
      { id: 2, title: "Someday", completed: false },
      { id: 3, title: "Soon", dueAt: day, completed: false },
      { id: 4, title: "Done", dueAt: 0, completed: true },
    ],
  };
  assertEquals(filterReminders(p, {}).map((r) => r.id), [3, 1, 2]);
  assertEquals(filterReminders(p, { status: "done" }).map((r) => r.id), [4]);
  assertEquals(
    filterReminders(p, { from: "1970-01-03" }).map((r) => r.id),
    [1],
  );
  assertEquals(filterReminders(p, { to: "1970-01-02" }).map((r) => r.id), [3]);
  assertEquals(filterReminders(p, { search: "some" }).map((r) => r.id), [2]);
});

Deno.test("suggestions: off only when XPENC says so", () => {
  assertEquals(suggestionsOff(x), null);
  assertEquals(suggestionsOff({ ...x, canSuggest: true }), null);
  assertMatch(
    suggestionsOff({ ...x, canSuggest: false }) ?? "",
    /turned suggestions off/,
  );
});

Deno.test("directions name the switch this XPENC has", () => {
  const off = { ...x, canSuggest: false };
  assertMatch(suggestionsOff(off)!, /"Suggest entries"/);
  assertMatch(suggestionsOff({ ...off, writes: {} })!, /"Let AI apps write"/);
  assertMatch(moreOff(x), /update/);
  assertMatch(moreOff({ ...x, writes: {} }), /Settings → CONECTR/);
});

// ── ExoMaps ──────────────────────────────────────────────────────────────

const e: ExomapsSnapshot = {
  format: "exomaps-ai",
  version: 1,
  updatedAt: 1,
  places: [
    { id: "h", name: "Home", lat: 16.705, lon: 74.2433, list: "Home" },
    {
      id: "r",
      name: "Rankala Lake",
      lat: 16.6946,
      lon: 74.2241,
      list: "Favourites",
      note: "evening walk",
    },
    { id: "p", name: "Pune office", lat: 18.5204, lon: 73.8567, list: "Work" },
  ],
  alarms: [
    {
      id: "a",
      label: "Home",
      lat: 16.705,
      lon: 74.2433,
      radiusM: 1500,
      trigger: "enter",
      enabled: true,
      repeatDays: [1, 2, 3, 4, 5],
    },
  ],
};

Deno.test("asExomaps checks the format", () => {
  assertEquals(asExomaps(e), e);
  assertEquals(asExomaps({ ...e, format: "planr-ai" }), null);
  assertEquals(asExomaps({ ...e, places: undefined }), null);
});

Deno.test("filterPlaces: search, list, nearest first", () => {
  assertEquals(filterPlaces(e, { search: "walk" }).map((p) => p.id), ["r"]);
  assertEquals(filterPlaces(e, { list: "work" }).map((p) => p.id), ["p"]);
  const near = filterPlaces(e, {
    near: { lat: 16.70, lon: 74.24, radiusM: 10000 },
  });
  assertEquals(near.map((p) => p.id), ["h", "r"]);
  assertEquals(typeof near[0].distanceM, "number");
});

Deno.test("distances and days read well", () => {
  const d = distanceM(16.705, 74.2433, 18.5204, 73.8567);
  assertEquals(d > 200000 && d < 215000, true);
  assertEquals(metres(500), "500 m");
  assertEquals(metres(1500), "1.5 km");
  assertEquals(metres(2000), "2 km");
  assertEquals(describeDays([1, 2, 3, 4, 5]), "Weekdays");
  assertEquals(describeDays([]), "Once");
  assertEquals(describeDays([5, 1]), "Mon, Fri");
});

Deno.test("trips: numbers only, filtered and totalled", () => {
  const day = Date.parse("2026-12-24");
  const withTrips: ExomapsSnapshot = {
    ...e,
    trips: [
      {
        id: "1",
        start: day,
        end: day + 1800000,
        mode: "Motorbike",
        distanceM: 12000,
        movingS: 1200,
        topKmh: 62,
        avgKmh: 36,
      },
      {
        id: "2",
        start: day - 86400000,
        end: day - 86000000,
        mode: "Walk",
        distanceM: 2000,
        movingS: 1500,
        topKmh: 6,
        avgKmh: 5,
      },
    ],
  };
  const all = summariseTrips(withTrips);
  assertEquals(all.trips.map((t) => t.id), ["1", "2"]);
  assertEquals(all.totals.distance, "14 km");
  assertEquals(all.totals.topKmh, 62);
  assertEquals(summariseTrips(withTrips, { mode: "walk" }).totals.count, 1);
  assertEquals(
    summariseTrips(withTrips, { fromMs: day }).trips[0].date,
    "2026-12-24",
  );
  assertEquals(summariseTrips(e).totals.count, 0);
  assertEquals(asExomaps(withTrips), withTrips);
});

// ── FITNS ────────────────────────────────────────────────────────────────

const f: FitnsSnapshot = {
  format: "fitns-ai",
  version: 1,
  updatedAt: 1,
  goals: { kcal: 2200, proteinG: 120, waterMl: 2500, steps: 8000 },
  days: [
    { date: "2026-12-24", steps: 900, kcal: 300, proteinG: 10, waterMl: 250 },
    {
      date: "2026-12-23",
      steps: 9000,
      kcal: 2100,
      proteinG: 100,
      waterMl: 0,
      sleepMinutes: 420,
    },
    { date: "2026-12-22", steps: 7000, kcal: 0, proteinG: 0, waterMl: 2000 },
  ],
  foodLog: [
    {
      date: "2026-12-24",
      meal: "breakfast",
      name: "Poha",
      serving: "1 plate",
      servings: 1,
      kcal: 300,
      proteinG: 6.2,
      carbsG: 50,
      fatG: 8,
    },
    {
      date: "2026-12-23",
      meal: "snacks",
      name: "Ice cream",
      kcal: 207,
      proteinG: 3.5,
      carbsG: 24,
      fatG: 11,
    },
    {
      date: "2026-12-23",
      meal: "lunch",
      name: "Dal rice",
      kcal: 550,
      proteinG: 18.1,
      carbsG: 90,
      fatG: 9,
    },
  ],
  exercises: ["Barbell bench press", "Dumbbell bench press", "Squat", "Plank"],
};

Deno.test("asFitns checks the format", () => {
  assertEquals(asFitns(f), f);
  assertEquals(asFitns({ ...f, version: 2 }), null);
  assertEquals(asFitns({ ...f, foodLog: undefined }), null);
  assertEquals(asFitns({ ...f, goals: null }), null);
});

Deno.test("days: averages skip empty days and the one still running", () => {
  const all = summariseDays(f);
  assertEquals(all.days.length, 3);
  assertEquals(all.averages, {
    steps: 8000,
    kcal: 2100, // nothing logged on the 22nd isn't a day without food
    proteinG: 100,
    waterMl: 2000,
    sleepMinutes: 420,
  });
  const one = summariseDays(f, { from: "2026-12-24" });
  assertEquals(one.days.map((d) => d.date), ["2026-12-24"]);
  assertEquals(one.averages.steps, null);
});

Deno.test("food: filtered, with each day's total", () => {
  const all = summariseFood(f);
  assertEquals(all.perDay, [
    { date: "2026-12-24", kcal: 300, proteinG: 6.2, carbsG: 50, fatG: 8 },
    { date: "2026-12-23", kcal: 757, proteinG: 21.6, carbsG: 114, fatG: 20 },
  ]);
  const names = (x: Parameters<typeof summariseFood>[1]) =>
    summariseFood(f, x).foods.map((e) => e.name);
  assertEquals(names({ search: "ICE" }), ["Ice cream", "Dal rice"]);
  assertEquals(names({ meal: "lunch" }), ["Dal rice"]);
  assertEquals(names({ to: "2026-12-23", meal: "snacks" }), ["Ice cream"]);
});

Deno.test("food is for the last week, give or take a time zone", () => {
  const now = Date.UTC(2026, 11, 24, 20);
  assertEquals(checkFoodDay(undefined, now), null);
  assertEquals(checkFoodDay("2026-12-24", now), null);
  assertEquals(checkFoodDay("2026-12-25", now), null); // already there in India
  assertEquals(checkFoodDay("2026-12-16", now), null);
  assertMatch(checkFoodDay("2026-12-26", now) ?? "", /hasn't happened/);
  assertMatch(checkFoodDay("2026-12-15", now) ?? "", /last 7 days/);
  assertMatch(checkFoodDay("yesterday", now) ?? "", /YYYY-MM-DD/);
});

Deno.test("the food line the phone shows", () => {
  assertEquals(
    foodSummary({ name: "Ice cream", kcal: 206.6 }),
    "Add Ice cream, 207 kcal",
  );
  assertEquals(
    foodSummary({
      name: "Ice cream",
      kcal: 207,
      serving: "1 cup",
      meal: "snacks",
      date: "2026-12-23",
    }),
    "Add Ice cream (1 cup), 207 kcal, to snacks on 23 Dec",
  );
});

Deno.test("a routine's exercises: whole names in any case, or a close one", () => {
  assertEquals(unknownExercises(f, ["squat", " Plank "]), []);
  assertEquals(unknownExercises(f, ["Bench press", "Moonwalk"]), [
    {
      name: "Bench press",
      didYouMean: ["Barbell bench press", "Dumbbell bench press"],
    },
    { name: "Moonwalk", didYouMean: [] },
  ]);
  assertEquals(
    unknownExercises({ ...f, exercises: undefined }, ["Squat"]),
    [],
  );
});
