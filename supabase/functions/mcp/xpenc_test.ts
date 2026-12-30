// deno test supabase/functions/mcp/xpenc_test.ts
import { assertEquals, assertThrows } from "jsr:@std/assert@1";
import { writeOff, type XpencSnapshot } from "./lib.ts";
import { XPENC_SUGGESTS } from "./xpenc.ts";

const s: XpencSnapshot = {
  format: "xpenc-ai",
  version: 1,
  updatedAt: 0,
  currency: "INR",
  writes: { goals: "ask", people: "auto" },
  accounts: [{ id: 1, name: "HDFC", type: "bank", balance: 0 }],
  categories: [{ id: 3, name: "Food", kind: "expense" }],
  transactions: [],
  people: [{ id: 2, name: "Parth", balance: 0 }],
};
const now = Date.parse("2026-12-30T06:00:00Z");
const make = (name: string, a: Record<string, unknown>, snapshot = s) => {
  const t = XPENC_SUGGESTS.find((t) => t.name === name)!;
  return t.make(snapshot, t.input.parse(a), now);
};

Deno.test("a module the user keeps to themselves is refused", () => {
  assertEquals(writeOff(s, "goals", "Goals"), null);
  assertEquals(/Loans → Write/.test(writeOff(s, "loans", "Loans")!), true);
  // An XPENC from before each module had its own choice.
  const old = { ...s, writes: undefined };
  assertEquals(writeOff(old, "transactions", "Transactions"), null);
  assertEquals(/update/.test(writeOff(old, "goals", "Goals")!), true);
});

Deno.test("payloads use the names XPENC reads", () => {
  assertEquals(
    make("propose_xpenc_goal", { name: "Bike", targetMinor: 5000000 }),
    {
      payload: { name: "Bike", target: 5000000 },
      summary: "New goal Bike, ₹50,000",
    },
  );
  assertEquals(
    make("propose_xpenc_person_entry", {
      personId: 2,
      direction: "theyOwe",
      amountMinor: 50000,
      date: "2026-12-30",
    }).summary,
    "Parth owes you ₹500 more",
  );
});

Deno.test("what XPENC would refuse is refused here", () => {
  const rule = {
    name: "Rent",
    kind: "expense",
    amountMinor: 100,
    accountId: 1,
    categoryId: 3,
    frequency: "monthly",
    startsOn: "2027-01-01",
  };
  make("propose_xpenc_auto_rule", rule);
  assertThrows(() =>
    make("propose_xpenc_auto_rule", { ...rule, accountId: 9 })
  );
  assertThrows(() =>
    make("propose_xpenc_auto_rule", { ...rule, kind: "income" })
  );
  assertThrows(() =>
    make("propose_xpenc_auto_rule", { ...rule, startsOn: "soon" })
  );
  assertThrows(() => make("propose_xpenc_holding_price", { id: 1, price: 2 }));
});

Deno.test("an Auto payment starts today or later, wherever the phone is", () => {
  const rule = (startsOn: string) =>
    make("propose_xpenc_auto_rule", {
      name: "Rent",
      kind: "expense",
      amountMinor: 100,
      accountId: 1,
      categoryId: 3,
      frequency: "monthly",
      startsOn,
    });
  // 06:00 UTC on the 30th is still the 29th in Hawaii.
  rule("2026-12-29");
  assertThrows(() => rule("2026-12-28"), Error, "today or later");
});

Deno.test("new categories, with their limits", () => {
  const phone = { ...s, canAddCategories: true };
  const add = (c: Record<string, unknown>, on = phone as typeof s) =>
    make("propose_xpenc_categories", { categories: [c] }, on);
  assertEquals(add({ name: "Subscriptions", emoji: "📺", limitMinor: 199900 }), {
    payload: {
      categories: [{
        name: "Subscriptions",
        kind: "expense",
        icon: "emoji:📺",
        limit: 199900,
      }],
    },
    summary: "New category: Subscriptions",
  });
  add({ name: "Snacks", parentId: 3 });
  const refused = (c: Record<string, unknown>, why: string) =>
    assertThrows(() => add(c), Error, why);
  refused({ name: "food " }, "id 3");
  refused({ name: "X", parentId: 9 }, "no category");
  refused({ name: "X", parentId: 3, kind: "income" }, "is for expense");
  refused({ name: "X", kind: "income", limitMinor: 5 }, "only count expenses");
  assertThrows(() => add({ name: "X" }, s), Error, "update");
  assertThrows(() =>
    make("propose_xpenc_categories", {
      budgetId: 9,
      categories: [{ name: "X" }],
    }, phone)
  );
});

Deno.test("a designed budget carries its categories and limits", () => {
  const phone = { ...s, canDesign: true };
  const design = (a: Record<string, unknown>, on = phone as typeof s) =>
    make("propose_xpenc_budget_design", { name: "50/30/20", ...a }, on);
  const needs = {
    name: "Needs",
    emoji: "🏠",
    color: "#2563EB",
    subcategories: [{ name: "Rent", limitMinor: 1500000 }],
  };
  assertEquals(
    design({ categories: [needs, { name: "Food", limitMinor: 800000 }] }),
    {
      payload: {
        name: "50/30/20",
        categories: [{
          name: "Needs",
          icon: "emoji:🏠",
          color: "#2563EB",
          children: [{ name: "Rent", color: "#2563EB", limit: 1500000 }],
        }, { name: "Food", limit: 800000 }],
      },
      summary: 'Set up the budget "50/30/20" with 3 categories',
    },
  );
  design({ categories: [{ name: "Food" }], totalMinor: 100 });
  const refused = (a: Record<string, unknown>, why: string) =>
    assertThrows(() => design(a), Error, why);
  refused({ categories: [{ name: "Food" }] }, "limitMinor");
  refused({ categories: [{ ...needs, limitMinor: 5 }] }, "not both");
  refused({ categories: [needs, { ...needs, name: "needs" }] }, "twice");
  refused({ categories: [needs], totalMinor: 5 }, "more than the total");
  refused({ categories: [needs], startDate: "2027-01-01" }, "both");
  // An XPENC that doesn't know it could only refuse it.
  assertThrows(() => design({ categories: [needs] }, s), Error, "update");
});

Deno.test("a trip can't end before it starts", () => {
  const trip = (startDate: string, endDate: string) =>
    make("propose_xpenc_trip", { name: "Goa", startDate, endDate });
  trip("2027-05-01", "2027-05-01");
  assertThrows(() => trip("2027-05-02", "2027-05-01"), Error, "before");
});

Deno.test("a payee to rename has to be there", () => {
  const payee = (name: string) => ({
    name,
    paid: 1,
    received: 0,
    count: 1,
    last: "2026-12-30",
  });
  const rename = (from: string, payees?: ReturnType<typeof payee>[]) =>
    make("propose_xpenc_payee_rename", { from, to: "Zomato" }, {
      ...s,
      payees,
    });
  rename("Zomatto", [payee("Zomatto")]);
  assertThrows(() => rename("Swigy", [payee("Zomatto")]), Error, "no payee");
  // XPENC sends the 300 largest: one it left out may still be there.
  rename("Swigy", Array.from({ length: 300 }, (_, i) => payee(`p${i}`)));
});
