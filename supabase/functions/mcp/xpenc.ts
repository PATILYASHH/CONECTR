// The `mcp` function's tools that suggest something in XPENC besides entries,
// reminders and budgets (those are in index.ts). No I/O here, so
// xpenc_test.ts covers it without a server. XPENC checks everything again.

import { z } from "npm:zod@4.6.7";
import {
  isDay,
  type Json,
  money,
  shortDay,
  ToolError,
  type XpencSnapshot,
} from "./lib.ts";

const day = z.string().describe("YYYY-MM-DD");
const minor = z.number().int().positive().describe(
  "In paise/cents: ₹450 is 45000",
);
const name = z.string().trim().min(1).max(40);
const note = z.string().max(300).optional();

type Payload = { [key: string]: Json | undefined };
export interface XpencTool {
  name: string;
  title: string;
  description: string;
  /** What the user allows it under, and what XPENC calls that. */
  module: string;
  moduleName: string;
  action: string;
  /** It changes what is there, rather than adding. */
  changes?: boolean;
  // deno-lint-ignore no-explicit-any
  input: z.ZodObject<any>;
  make(
    s: XpencSnapshot,
    // deno-lint-ignore no-explicit-any
    a: any,
    now?: number,
  ): { payload: Payload; summary: string };
}

function days(a: Record<string, unknown>, ...fields: string[]) {
  for (const f of fields) {
    if (a[f] != null && !isDay(a[f] as string)) {
      throw new ToolError(`${f} must be YYYY-MM-DD`);
    }
  }
}

function account(s: XpencSnapshot, id: number) {
  const a = s.accounts.find((a) => a.id === id);
  if (!a) {
    throw new ToolError(
      `no account with id ${id} — call xpenc_accounts for the ids`,
    );
  }
  return a;
}

const look = {
  name,
  emoji: z.string().trim().min(1).max(16).optional().describe(
    "One emoji, its icon if the category is new",
  ),
  limitMinor: minor.optional(),
};
const colour = z.string().regex(/^#[0-9a-fA-F]{6}$/);

interface DesignSub {
  name: string;
  emoji?: string;
  limitMinor?: number;
}
interface DesignMain extends DesignSub {
  color?: string;
  subcategories?: DesignSub[];
}

/** What's wrong with a designed budget, or null. */
function checkDesign(mains: DesignMain[], total?: number): string | null {
  const twice = (names: string[]) => {
    const seen = new Set<string>();
    return names.find((n) => {
      const key = n.trim().toLowerCase();
      return seen.has(key) || !seen.add(key);
    });
  };
  const main = twice(mains.map((m) => m.name));
  if (main) return `"${main}" is a main category twice`;
  let sum = 0;
  let missing: string | undefined;
  let limits = 0;
  let count = 0;
  for (const m of mains) {
    const subs = m.subcategories ?? [];
    const sub = twice(subs.map((c) => c.name));
    if (sub) return `"${sub}" is in "${m.name}" twice`;
    const onSubs = subs.some((c) => c.limitMinor != null);
    if (onSubs && m.limitMinor != null) {
      return `give "${m.name}" a limit or its subcategories, not both: a main category's limit already covers them`;
    }
    count += 1 + subs.length;
    for (const c of onSubs ? subs : [m]) {
      if (c.limitMinor == null) missing ??= c.name;
      else {
        sum += c.limitMinor;
        limits++;
      }
    }
  }
  if (count > 100) return "at most 100 categories";
  if (total == null && missing) {
    return `give "${missing}" a limitMinor, or set totalMinor`;
  }
  if (!limits && total == null) return "a budget needs limits, or a total";
  return total != null && sum > total
    ? "the limits add up to more than the total"
    : null;
}

export const XPENC_SUGGESTS: XpencTool[] = [
  {
    name: "propose_xpenc_budget_design",
    title: "Suggest a whole XPENC budget, categories included",
    description:
      "Queues a complete named budget as one suggestion: main categories, their subcategories and the limits. XPENC makes the ones that are missing and saves the structure as a category template. Use the exact names from xpenc_accounts for categories the user has: those are kept, and a main category named as a subcategory here is moved there with its history. Nothing is deleted. Always waits for the user, whatever they allowed.",
    module: "budgets",
    moduleName: "Budgets",
    action: "design_budget",
    changes: true,
    input: z.object({
      name: z.string().trim().min(1).max(60).describe(
        "Of the budget and the template",
      ),
      categories: z.array(z.object({
        ...look,
        color: colour.optional().describe("Like #2563EB"),
        subcategories: z.array(z.object(look)).max(40).optional(),
      })).min(1).max(40).describe(
        "Money-out main categories. Put each limit on a main category, or on all of its subcategories",
      ),
      totalMinor: minor.optional().describe(
        "One limit over everything. Leave out to use the sum of the limits",
      ),
      startDate: day.optional(),
      endDate: day.optional(),
      renewsMonthly: z.boolean().optional().describe(
        "With dates: true if the limits are per month",
      ),
      note: z.string().max(200).optional(),
    }),
    make: (s, { categories, totalMinor, ...a }) => {
      if (!s.canDesign) {
        throw new ToolError(
          "This XPENC can't take a whole budget yet, so nothing was queued. The user needs to update XPENC and open it once.",
        );
      }
      days(a, "startDate", "endDate");
      if ((a.startDate == null) !== (a.endDate == null)) {
        throw new ToolError("give both startDate and endDate");
      }
      if (a.startDate != null && a.endDate < a.startDate) {
        throw new ToolError("endDate is before startDate");
      }
      const mains = categories as DesignMain[];
      const bad = checkDesign(mains, totalMinor);
      if (bad) throw new ToolError(bad);
      const item = (c: DesignSub, color?: string) => ({
        name: c.name,
        ...(c.emoji && { icon: `emoji:${c.emoji}` }),
        ...(color && { color }),
        ...(c.limitMinor != null && { limit: c.limitMinor }),
      });
      const count = mains.reduce(
        (n, m) => n + 1 + (m.subcategories?.length ?? 0),
        0,
      );
      return {
        payload: {
          ...a,
          ...(totalMinor != null && { amount: totalMinor }),
          categories: mains.map((m) => ({
            ...item(m, m.color),
            ...(m.subcategories?.length && {
              children: m.subcategories.map((c) => item(c, m.color)),
            }),
          })),
        },
        summary: `Set up the budget "${a.name}" with ${count} ${
          count === 1 ? "category" : "categories"
        }`,
      };
    },
  },
  {
    name: "propose_xpenc_categories",
    title: "Suggest new XPENC categories",
    description:
      "Queues one or more new categories or sub-categories, each with a limit if you give one. The limits go in the user's own budget budgetId, or in Monthly (the per-category limits) without it.",
    module: "budgets",
    moduleName: "Budgets",
    action: "add_categories",
    input: z.object({
      categories: z.array(z.object({
        ...look,
        kind: z.enum(["expense", "income"]).default("expense"),
        parentId: z.number().int().optional().describe(
          "The main category it goes under; leave out for a main one",
        ),
        color: colour.optional().describe("Like #2563EB"),
      })).min(1).max(20),
      budgetId: z.number().int().optional().describe(
        "From xpenc_plans (ownBudgets)",
      ),
    }),
    make: (s, { categories, budgetId }) => {
      if (!s.canAddCategories) {
        throw new ToolError(
          "This XPENC can't take new categories yet, so nothing was queued. The user needs to update XPENC and open it once.",
        );
      }
      const budget = s.ownBudgets?.find((b) => b.id === budgetId);
      if (budgetId != null && !budget) {
        throw new ToolError(
          `no budget with id ${budgetId} — call xpenc_plans for the ids`,
        );
      }
      const seen = new Set<string>();
      for (const c of categories) {
        const key = (kind: string, parent: number | undefined, n: string) =>
          `${kind}|${parent ?? ""}|${n.trim().toLowerCase()}`;
        const mine = key(c.kind, c.parentId, c.name);
        if (seen.has(mine)) throw new ToolError(`"${c.name}" is there twice`);
        seen.add(mine);
        const same = s.categories.find((x) =>
          key(x.kind, x.parent ?? undefined, x.name) === mine
        );
        if (same) {
          throw new ToolError(
            `"${c.name}" is in XPENC already, with id ${same.id}`,
          );
        }
        if (c.parentId != null) {
          const main = s.categories.find((x) => x.id === c.parentId);
          if (!main) {
            throw new ToolError(
              `no category with id ${c.parentId} — call xpenc_accounts for the ids`,
            );
          }
          if (main.parent != null) {
            throw new ToolError(
              `"${main.name}" is a sub-category; pick a main one`,
            );
          }
          if (main.kind !== c.kind) {
            throw new ToolError(`"${main.name}" is for ${main.kind}`);
          }
          if (budget?.categories.some((b) => b.categoryId === main.id)) {
            throw new ToolError(
              `"${budget.name}" has "${main.name}", which already covers "${c.name}" — leave budgetId out`,
            );
          }
        }
        if (c.kind === "income" && c.limitMinor != null) {
          throw new ToolError("budgets only count expenses");
        }
      }
      const names = categories.map((c: { name: string }) => c.name).join(", ");
      return {
        payload: {
          ...(budgetId != null && { budgetId }),
          // deno-lint-ignore no-explicit-any
          categories: categories.map((c: any) => ({
            name: c.name,
            kind: c.kind,
            ...(c.parentId != null && { parentId: c.parentId }),
            ...(c.emoji && { icon: `emoji:${c.emoji}` }),
            ...(c.color && { color: c.color }),
            ...(c.limitMinor != null && { limit: c.limitMinor }),
          })),
        },
        summary: `New ${
          categories.length === 1 ? "category" : "categories"
        }: ${names}`,
      };
    },
  },
  {
    name: "propose_xpenc_account",
    title: "Suggest an XPENC account",
    description: "Queues a new cash, bank or prepaid account.",
    module: "accounts",
    moduleName: "Accounts",
    action: "add_account",
    input: z.object({
      name,
      type: z.enum(["cash", "bank", "prepaidBalance"]),
      balanceMinor: z.number().int().default(0).describe("What it holds now"),
    }),
    make: (s, { balanceMinor, ...a }) => ({
      payload: { ...a, balance: balanceMinor },
      summary: `New account ${a.name}, ${money(balanceMinor, s.currency)}`,
    }),
  },
  {
    name: "propose_xpenc_loan",
    title: "Suggest an XPENC loan",
    description: "Queues a loan the user is paying off.",
    module: "loans",
    moduleName: "Loans",
    action: "add_loan",
    input: z.object({
      name,
      principalMinor: minor,
      emiMinor: minor.optional(),
      ratePct: z.number().min(0).max(100).optional(),
      tenureMonths: z.number().int().min(1).max(600).optional(),
      startDate: day.optional(),
    }),
    make: (s, { principalMinor, emiMinor, ...a }) => {
      days(a, "startDate");
      return {
        payload: {
          ...a,
          principal: principalMinor,
          ...(emiMinor != null && { emi: emiMinor }),
        },
        summary: `New loan ${a.name}, ${money(principalMinor, s.currency)}`,
      };
    },
  },
  {
    name: "propose_xpenc_goal",
    title: "Suggest an XPENC savings goal",
    description: "Queues a new savings goal. It moves no money.",
    module: "goals",
    moduleName: "Goals",
    action: "add_goal",
    input: z.object({
      name,
      targetMinor: minor,
      targetDate: day.optional(),
    }),
    make: (s, { targetMinor, ...a }) => {
      days(a, "targetDate");
      return {
        payload: { ...a, target: targetMinor },
        summary: `New goal ${a.name}, ${money(targetMinor, s.currency)}`,
      };
    },
  },
  {
    name: "propose_xpenc_person_entry",
    title: "Suggest money lent or borrowed in XPENC",
    description:
      "Queues an entry with a person: theyOwe when the user gave them money, iOwe when they gave the user money (also a repayment). Use personId from xpenc_plans, or person with a name for someone new.",
    module: "people",
    moduleName: "People",
    action: "add_person_entry",
    input: z.object({
      personId: z.number().int().optional(),
      person: z.string().trim().min(1).max(60).optional(),
      direction: z.enum(["theyOwe", "iOwe"]),
      amountMinor: minor,
      date: day,
      dueDate: day.optional(),
      accountId: z.number().int().optional().describe(
        "The account the money moved through; leave out if none did",
      ),
      note,
    }),
    make: (s, { amountMinor, ...a }) => {
      days(a, "date", "dueDate");
      if ((a.personId == null) === (a.person == null)) {
        throw new ToolError("give either personId or person");
      }
      if (a.accountId != null) account(s, a.accountId);
      // Someone the user is even with isn't in the list: XPENC knows them.
      const who = a.person ??
        s.people?.find((p) => p.id === a.personId)?.name ??
        `person #${a.personId}`;
      const amount = money(amountMinor, s.currency);
      return {
        payload: { ...a, amount: amountMinor },
        summary: a.direction === "theyOwe"
          ? `${who} owes you ${amount} more`
          : `You got ${amount} from ${who}`,
      };
    },
  },
  {
    name: "propose_xpenc_auto_rule",
    title: "Suggest an XPENC Auto payment",
    description:
      "Queues a recurring expense or income that XPENC then adds by itself each time.",
    module: "autoRules",
    moduleName: "Auto payments",
    action: "add_auto_rule",
    input: z.object({
      name: z.string().trim().min(1).max(60),
      kind: z.enum(["expense", "income"]),
      amountMinor: minor,
      accountId: z.number().int(),
      categoryId: z.number().int(),
      frequency: z.enum(["daily", "weekly", "biweekly", "monthly", "yearly"]),
      startsOn: day.describe("The first one, YYYY-MM-DD: today or later"),
      payee: z.string().max(80).optional(),
      note,
    }),
    make: (s, { amountMinor, ...a }, now = Date.now()) => {
      days(a, "startsOn");
      // The phone's own day isn't known here: the earliest there is anywhere.
      const today = new Date(now - 12 * 3600000).toISOString().slice(0, 10);
      if (a.startsOn < today) {
        throw new ToolError("startsOn must be today or later");
      }
      const acc = account(s, a.accountId);
      const c = s.categories.find((c) => c.id === a.categoryId);
      if (c?.kind !== a.kind) {
        throw new ToolError(`categoryId must be an ${a.kind} category`);
      }
      return {
        payload: { ...a, amount: amountMinor },
        summary: `Auto ${a.kind} ${a.name}, ${
          money(amountMinor, acc.currency ?? s.currency)
        } ${a.frequency} from ${shortDay(a.startsOn)}`,
      };
    },
  },
  {
    name: "propose_xpenc_trip",
    title: "Suggest an XPENC trip or event",
    description:
      "Queues a trip or event. With dates it starts and ends by itself, and what's spent meanwhile counts towards it.",
    module: "trips",
    moduleName: "Trips & events",
    action: "add_trip",
    input: z.object({
      name,
      startDate: day.optional(),
      endDate: day.optional(),
      budgetMinor: minor.optional(),
    }),
    make: (s, { budgetMinor, ...a }) => {
      days(a, "startDate", "endDate");
      if (a.startDate && a.endDate && a.endDate < a.startDate) {
        throw new ToolError("endDate is before startDate");
      }
      return {
        payload: { ...a, ...(budgetMinor != null && { budget: budgetMinor }) },
        summary: `New trip ${a.name}${
          a.startDate ? `, from ${shortDay(a.startDate)}` : ""
        }${budgetMinor != null ? `, ${money(budgetMinor, s.currency)}` : ""}`,
      };
    },
  },
  {
    name: "propose_xpenc_holding",
    title: "Suggest an XPENC investment",
    description:
      "Queues something held: a share, fund, coin or gold. Prices are per unit in whole currency (₹2,500.50 is 2500.5), not in paise.",
    module: "investments",
    moduleName: "Investments",
    action: "add_holding",
    input: z.object({
      group: name.describe('Such as "Stocks"; made if it isn\'t there'),
      name: z.string().trim().min(1).max(60),
      symbol: z.string().max(20).optional(),
      quantity: z.number().positive(),
      buyPrice: z.number().min(0),
      currentPrice: z.number().min(0).optional(),
      boughtAt: day,
      note,
    }),
    make: (_s, a) => {
      days(a, "boughtAt");
      return {
        payload: a,
        summary: `New holding ${a.name}: ${a.quantity} at ${a.buyPrice}`,
      };
    },
  },
  {
    name: "propose_xpenc_holding_price",
    title: "Suggest a new price for an XPENC investment",
    description:
      "Queues today's price per unit, in whole currency, for a holding from xpenc_more.",
    module: "investments",
    moduleName: "Investments",
    action: "update_holding_price",
    changes: true,
    input: z.object({
      id: z.number().int(),
      price: z.number().min(0),
    }),
    make: (s, a) => {
      const h = s.investments?.find((h) => h.id === a.id && !h.closed);
      if (!h) {
        throw new ToolError(
          `no open holding with id ${a.id} — call xpenc_more for the ids`,
        );
      }
      return { payload: a, summary: `Price of ${h.name}: ${a.price}` };
    },
  },
  {
    name: "propose_xpenc_payee_rename",
    title: "Suggest renaming an XPENC payee",
    description:
      "Queues a new name for a payee on every past entry. With the name of another payee the two become one, and that can't be undone.",
    module: "payees",
    moduleName: "Payees",
    action: "rename_payee",
    changes: true,
    input: z.object({
      from: z.string().min(1).max(80).describe("Exactly as xpenc_more has it"),
      to: z.string().trim().min(1).max(80),
    }),
    make: (s, a) => {
      // XPENC sends the 300 largest: with fewer, that's everyone.
      const all = s.payees && s.payees.length < 300 ? s.payees : null;
      if (all && !all.some((p) => p.name === a.from)) {
        throw new ToolError(
          `no payee "${a.from}" — call xpenc_more for the names`,
        );
      }
      return {
        payload: a,
        summary: `Rename the payee ${a.from} to ${a.to}`,
      };
    },
  },
];
