// deno test supabase/functions/mcp
import {
  assert,
  assertEquals,
  assertMatch,
  assertThrows,
} from "jsr:@std/assert@1";
import { z } from "npm:zod@4.6.7";
import { type PlanrSnapshot, ToolError } from "./lib.ts";
import { asksFirst, PLANR_READS, PLANR_SUGGESTS, suggest } from "./planr.ts";

const NOW = Date.parse("2026-12-26T12:00:00Z");

const ALL = (
  "add_reminder update_reminder complete_reminder reopen_reminder delete_reminder add_list update_list delete_list " +
  "add_alarm update_alarm set_alarm_enabled skip_alarm delete_alarm add_alarm_group update_alarm_group set_alarm_group_enabled delete_alarm_group " +
  "add_routine update_routine set_routine_enabled run_routine stop_routine delete_routine " +
  "add_note update_note append_note pin_note archive_note delete_note set_look"
).split(" ");

const early = {
  snooze: 5,
  snoozeTimes: 3,
  volume: 70,
  sound: "phone",
  startQuietly: true,
  readAloud: false,
  vibrate: true,
  pattern: "basic",
  stopBySums: false,
  planAfter: false,
} as const;

/** As PLANR 0.10 writes it, with everything shared. */
const p: PlanrSnapshot = {
  format: "planr-ai",
  version: 1,
  updatedAt: NOW,
  actions: ALL,
  without: ["add_alarm", "update_alarm", "set_alarm_enabled"],
  sees: { reminders: true, alarms: true, names: true },
  look: { theme: "classic", mode: "auto" },
  lists: [{ id: 1, name: "Home", colour: "green" }, {
    id: 2,
    name: "XPENC",
    colour: "orange",
  }],
  reminders: [
    {
      id: 1,
      title: "Buy a cake",
      notes: null,
      dueAt: Date.parse("2026-12-27T04:30:00Z"),
      due: "2026-12-27T10:00+05:30",
      allDay: false,
      listId: 1,
      completed: false,
      repeat: "weekly",
      early: 30,
      rings: true,
    },
    {
      id: 2,
      title: "Mum's birthday",
      dueAt: Date.parse("2027-01-01T18:30:00Z"),
      due: "2027-01-02",
      allDay: true,
      completed: false,
      repeat: "yearly",
      pinned: true,
    },
    { id: 3, title: "Old", dueAt: null, completed: true },
    {
      id: 4,
      title: "Rent",
      dueAt: Date.parse("2026-12-31T18:30:00Z"),
      due: "2027-01-01",
      allDay: true,
      listId: 2,
      completed: false,
      xpenc: true,
    },
  ],
  alarms: [
    {
      id: 1,
      name: "Early",
      time: "07:00",
      days: [1, 2, 3, 4, 5],
      groupId: 1,
      next: "2026-12-28T07:00",
      on: true,
      ...early,
    },
    {
      id: 2,
      name: "",
      time: "09:15",
      date: "2026-12-30",
      next: "2026-12-30T09:15",
      on: true,
      ...early,
    },
    {
      id: 3,
      name: "Gym",
      time: "06:30",
      days: [6],
      groupId: 2,
      on: true,
      ...early,
    },
    {
      id: 4,
      name: "Late",
      time: "10:00",
      days: [7],
      next: "2027-01-03T10:00",
      skips: "2026-12-27T10:00",
      on: true,
      ...early,
    },
    { id: 5, name: "Nap", time: "15:00", on: false, ...early },
  ],
  alarmGroups: [{ id: 1, name: "Work", on: true }, {
    id: 2,
    name: "Sport",
    on: false,
  }],
  routines: [
    {
      id: 1,
      name: "Leaving home",
      on: true,
      running: false,
      when: "You leave Home, Mon to Fri",
      then: "Wi-Fi off, then show today's plan",
      match: "all",
      conditions: [
        { type: "place", place: "Home", there: false, metres: 150 },
        { type: "days", days: [1, 2, 3, 4, 5] },
      ],
      steps: [{ type: "wifi", on: false }, { type: "todays_plan" }],
      putBack: true,
    },
    {
      id: 2,
      name: "Music",
      running: false,
      when: "You run it",
      then: "Connect Old Speaker",
      match: "any",
      conditions: [{ type: "by_hand" }],
      steps: [{ type: "connect_device", device: "Old Speaker" }],
      putBack: false,
      needs: ["Old Speaker isn't paired"],
    },
    {
      id: 3,
      name: "Bedtime",
      on: true,
      running: true,
      when: "23:00 to 07:00",
      then: "Do Not Disturb on",
      match: "all",
      conditions: [{ type: "time", from: "23:00", to: "07:00" }],
      steps: [{ type: "do_not_disturb", on: true }],
      putBack: true,
    },
  ],
  routineKit: {
    oneTap: ["wifi", "bluetooth"],
    places: { ready: true, names: ["Home", "Office"] },
    devices: [{ name: "JBL Flip", playsSound: true }, {
      name: "Watch",
      playsSound: false,
    }],
    networks: ["Office"],
    tags: { ready: true, names: ["Desk", "04:B7"] },
    computer: { ready: true },
  },
  notes: [
    {
      id: 1,
      title: "Ideas",
      body: "A boat",
      updatedAt: 100,
    },
    {
      id: 2,
      title: "Packing",
      body: "☑ Socks\nHat",
      items: [{ text: "Socks", done: true }, { text: "Hat", done: false }],
      updatedAt: 300,
      pinned: true,
    },
    { id: 3, title: "Diary", body: "Long…", updatedAt: 200, cut: true },
  ],
};

/** PLANR 0.9 says nothing about what it knows. */
const old: PlanrSnapshot = {
  format: "planr-ai",
  version: 1,
  updatedAt: NOW,
  lists: [{ id: 1, name: "Home" }],
  reminders: [{ id: 1, title: "Buy a cake", completed: false, listId: 1 }],
  notes: [],
};

// deno-lint-ignore no-explicit-any
type Any = any;

/** What the AI app sends goes through the tool's own schema first, as on the server. */
function ask(name: string, args: unknown, s: PlanrSnapshot = p) {
  const tool = PLANR_SUGGESTS.find((t) => t.name === name);
  assert(tool, `no tool called ${name}`);
  return suggest(tool, s, tool.input.parse(args), NOW);
}

function refuses(name: string, args: unknown, why: RegExp, s?: PlanrSnapshot) {
  const e = assertThrows(() => ask(name, args, s));
  // Either the schema or the tool: both say why in words.
  assertMatch(
    e instanceof z.ZodError ? z.prettifyError(e) : (e as Error).message,
    why,
  );
  if (!(e instanceof z.ZodError)) assert(e instanceof ToolError, String(e));
}

function read(name: string, args: unknown = {}, s: PlanrSnapshot = p): Any {
  const tool = PLANR_READS.find((t) => t.name === name);
  assert(tool, `no tool called ${name}`);
  return tool.read(s, tool.input.parse(args));
}

// ── Reading ────────────────────────────────────────────────────────────────

Deno.test("reminders come with the phone's own times", () => {
  const r = read("planr_reminders");
  assertEquals(r.matched, 3);
  assertEquals(r.lists, p.lists);
  assertEquals(r.reminders[0], {
    id: 1,
    title: "Buy a cake",
    due: "2026-12-27T10:00+05:30",
    dueAt: Date.parse("2026-12-27T04:30:00Z"),
    allDay: false,
    list: "Home",
    repeat: "weekly",
    early: 30,
    rings: true,
    completed: false,
  });
  // All day on the 2nd, though that begins on the 1st in UTC.
  const birthday = read("planr_reminders", {
    from: "2027-01-02",
    to: "2027-01-02",
  });
  assertEquals(birthday.reminders.map((r: Any) => r.due), ["2027-01-02"]);
  assertEquals(birthday.reminders[0].pinned, true);
  assertEquals(
    read("planr_reminders", { listId: 2 }).reminders[0].from,
    "XPENC",
  );
});

Deno.test("reminders of PLANR 0.9 are read as before", () => {
  const r = read("planr_reminders", { from: "2026-12-20", to: "2026-12-20" }, {
    ...old,
    reminders: [{
      id: 1,
      title: "Call",
      dueAt: Date.parse("2026-12-20T09:00:00Z"),
      completed: false,
    }],
  });
  assertEquals(r.reminders[0].due, "2026-12-20T09:00:00.000Z");
});

Deno.test("notes: newest first, a checklist as its items", () => {
  const r = read("planr_notes");
  assertEquals(r.notes.map((n: Any) => n.id), [2, 3, 1]);
  assertEquals(r.notes[0], {
    id: 2,
    title: "Packing",
    items: [{ text: "Socks", done: true }, { text: "Hat", done: false }],
    updatedAt: 300,
    pinned: true,
  });
  assertEquals(r.notes[1].cut, true);
  assertEquals(read("planr_notes", { search: "hat" }).matched, 1);
});

Deno.test("alarms: when they ring next, and why one doesn't", () => {
  const r = read("planr_alarms");
  assertEquals(r.alarms.map((a: Any) => a.id), [1, 2, 3, 4, 5]);
  assertEquals(r.alarms[0].group, "Work");
  assertEquals(r.alarms[0].rings, "07:00 on weekdays");
  assertEquals(r.alarms[0].next, "2026-12-28T07:00");
  assertEquals(r.alarms[1].rings, "30 Dec 09:15");
  assertEquals(r.alarms[2].quiet, "Its group Sport is off");
  assertEquals(r.alarms[4].rings, "15:00, once");
  assertEquals(r.groups, [
    { id: 1, name: "Work", on: true, alarms: 1 },
    { id: 2, name: "Sport", on: false, alarms: 1 },
  ]);
  assertEquals(
    read("planr_alarms", { status: "off" }).alarms.map((a: Any) => a.id),
    [5],
  );
});

Deno.test("routines come with what this phone can do in one", () => {
  const r = read("planr_routines");
  assertEquals(r.routines, p.routines);
  assertEquals(r.thisPhone, p.routineKit);
});

Deno.test("what isn't shared says how to share it", () => {
  const closed: PlanrSnapshot = {
    ...p,
    sees: { reminders: false, alarms: false, names: false },
    lists: [],
    reminders: [],
    notes: [],
    alarms: undefined,
    alarmGroups: undefined,
    routines: undefined,
    routineKit: undefined,
  };
  for (const name of ["planr_reminders", "planr_notes"]) {
    const e = assertThrows(() => read(name, {}, closed), ToolError);
    assertMatch(e.message, /Connected apps.*"Reminders and notes"/);
  }
  for (const name of ["planr_alarms", "planr_routines"]) {
    const e = assertThrows(() => read(name, {}, closed), ToolError);
    assertMatch(e.message, /Connected apps.*"Alarms and routines"/);
    assertMatch(
      assertThrows(() => read(name, {}, old), ToolError).message,
      /update PLANR/,
    );
  }
  // Changing something needs its id, adding something doesn't.
  refuses(
    "propose_planr_update",
    { id: 1, delete: true },
    /doesn't share/,
    closed,
  );
  refuses(
    "propose_planr_alarm_change",
    { id: 1, change: "off" },
    /doesn't share/,
    closed,
  );
  refuses(
    "propose_planr_routine_change",
    { id: 1, change: "run" },
    /doesn't share/,
    closed,
  );
  refuses(
    "propose_planr_note_change",
    { id: 1, change: "pin" },
    /doesn't share/,
    closed,
  );
  assertEquals(
    ask("propose_planr_alarm", { time: "07:00", group: "Work" }, closed)
      .payload,
    { time: "07:00", group: "Work" },
  );
});

// ── Whether PLANR asks ─────────────────────────────────────────────────────

Deno.test("PLANR says what it does without asking", () => {
  const asks = (s: PlanrSnapshot, action: string, payload = {}) =>
    asksFirst(s, { action, payload });
  assertEquals(asks(p, "add_alarm"), false);
  assertEquals(asks(p, "delete_alarm"), true);
  assertEquals(asks(old, "add_reminder"), true);
  // What reaches beyond the phone always asks.
  const free = { ...p, without: ["add_routine", "update_routine"] };
  const volume = { type: "media_volume", percent: 20 };
  const lock = { type: "on_computer", command: "lockPc" };
  assertEquals(asks(free, "add_routine", { steps: [volume] }), false);
  assertEquals(asks(free, "add_routine", { steps: [volume, lock] }), true);
  assertEquals(asks(free, "update_routine", { id: 1, steps: [lock] }), true);
  assertEquals(asks(free, "update_routine", { id: 1, name: "B" }), false);
});

// ── An older PLANR ─────────────────────────────────────────────────────────

Deno.test("PLANR 0.9 gets what it knows, and nothing that it would drop", () => {
  assertEquals(
    ask("propose_planr_reminder", {
      title: "Call Parth",
      at: "2026-12-27T09:00:00+05:30",
      listId: 1,
    }, old).payload,
    {
      title: "Call Parth",
      dueAt: Date.parse("2026-12-27T03:30:00Z"),
      allDay: false,
      listId: 1,
    },
  );
  assertEquals(
    ask("propose_planr_update", { id: 1, complete: true }, old).action,
    "complete_reminder",
  );
  refuses(
    "propose_planr_reminder",
    {
      title: "Call Parth",
      date: "2026-12-27",
      repeat: "daily",
      rings: true,
    },
    /too old for: repeat, rings.*update PLANR/,
    old,
  );
  refuses(
    "propose_planr_alarm",
    { time: "07:00" },
    /too old.*update PLANR/,
    old,
  );
  refuses("propose_planr_update", { id: 1, delete: true }, /too old/, old);
  refuses("propose_planr_look", { theme: "noir" }, /too old/, old);
  refuses(
    "propose_planr_note",
    { title: "Packing", items: [{ text: "Hat" }] },
    /too old/,
    old,
  );
});

// ── Reminders and lists ────────────────────────────────────────────────────

Deno.test("a new reminder, with everything", () => {
  assertEquals(
    ask("propose_planr_reminder", {
      title: "Water the plants",
      at: "2026-12-27T09:00:00+05:30",
      notes: "The big ones twice",
      list: "home",
      repeat: "weekly",
      early: 30,
      rings: true,
      pinned: true,
    }),
    {
      action: "add_reminder",
      payload: {
        title: "Water the plants",
        notes: "The big ones twice",
        dueAt: Date.parse("2026-12-27T03:30:00Z"),
        allDay: false,
        listId: 1,
        repeat: "weekly",
        early: 30,
        rings: true,
        pinned: true,
      },
      summary:
        "New reminder: Water the plants, 27 Dec 09:00, every week, with alarm, in Home",
    },
  );
  const garden = ask("propose_planr_reminder", {
    title: "Sow",
    date: "2027-03-01",
    list: "Garden",
  });
  assertEquals(garden.payload, {
    title: "Sow",
    date: "2027-03-01",
    allDay: true,
    list: "Garden",
  });
  assertEquals(
    garden.summary,
    "New reminder: Sow, 1 Mar, all day, in the new list Garden",
  );
  refuses("propose_planr_reminder", { title: "When?" }, /`at`.*or `date`/);
  refuses(
    "propose_planr_reminder",
    { title: " ", date: "2027-03-01" },
    /title/,
  );
  refuses(
    "propose_planr_reminder",
    { title: "A", date: "2027-02-30" },
    /YYYY-MM-DD/,
  );
  refuses("propose_planr_reminder", {
    title: "A",
    date: "2027-03-01",
    at: "2027-03-01T09:00:00Z",
  }, /one of/);
  refuses("propose_planr_reminder", {
    title: "A",
    date: "2027-03-01",
    listId: 9,
  }, /list with id 9/);
  refuses("propose_planr_reminder", {
    title: "A",
    date: "2027-03-01",
    early: 20000,
  }, /early/);
});

Deno.test("a reminder is changed, ticked off, put back or deleted", () => {
  assertEquals(
    ask("propose_planr_update", {
      id: 1,
      title: "Buy two cakes",
      at: "2026-12-27T11:00:00+05:30",
      repeat: "none",
      list: "",
      notes: "",
    }),
    {
      action: "update_reminder",
      payload: {
        id: 1,
        title: "Buy two cakes",
        notes: "",
        dueAt: Date.parse("2026-12-27T05:30:00Z"),
        listId: null,
        repeat: "none",
      },
      summary:
        'Change "Buy a cake": new title "Buy two cakes", 27 Dec 11:00, no repeat, no list, no details',
    },
  );
  assertEquals(
    ask("propose_planr_update", { id: 2, noDate: true }).payload,
    { id: 2, noDate: true },
  );
  assertEquals(ask("propose_planr_update", { id: 1, complete: true }), {
    action: "complete_reminder",
    payload: { id: 1 },
    summary: "Tick off: Buy a cake",
  });
  assertEquals(ask("propose_planr_update", { id: 3, complete: false }), {
    action: "reopen_reminder",
    payload: { id: 3 },
    summary: "Put back on the list: Old",
  });
  assertEquals(ask("propose_planr_update", { id: 4, delete: true }), {
    action: "delete_reminder",
    payload: { id: 4 },
    summary: "Delete the reminder: Rent",
  });
  refuses(
    "propose_planr_update",
    { id: 9, complete: true },
    /No reminder with id 9/,
  );
  refuses("propose_planr_update", { id: 1 }, /Nothing to change/);
  refuses("propose_planr_update", { id: 3, complete: true }, /done already/);
  refuses("propose_planr_update", { id: 1, complete: false }, /isn't done/);
  refuses(
    "propose_planr_update",
    { id: 1, complete: true, title: "B" },
    /on its own/,
  );
  refuses("propose_planr_update", { id: 4, title: "B" }, /XPENC/);
  refuses("propose_planr_update", { id: 3, repeat: "daily" }, /can't repeat/);
  refuses(
    "propose_planr_update",
    { id: 1, noDate: true, repeat: "daily" },
    /can't repeat/,
  );
});

Deno.test("lists", () => {
  assertEquals(ask("propose_planr_list", { name: "Garden", colour: "teal" }), {
    action: "add_list",
    payload: { name: "Garden", colour: "teal" },
    summary: "New list: Garden, teal",
  });
  assertEquals(ask("propose_planr_list", { id: 1, name: "House" }), {
    action: "update_list",
    payload: { id: 1, name: "House" },
    summary: "Change the list Home: new name House",
  });
  assertEquals(ask("propose_planr_list", { id: 1, delete: true }), {
    action: "delete_list",
    payload: { id: 1 },
    summary: "Delete the list: Home. Its reminders stay",
  });
  assertEquals(
    ask("propose_planr_list", { id: 1, name: "HOME" }).payload,
    { id: 1, name: "HOME" },
  );
  refuses("propose_planr_list", { colour: "teal" }, /name/);
  refuses(
    "propose_planr_list",
    { name: " home " },
    /already a list called Home.*id 1/,
  );
  refuses("propose_planr_list", { delete: true }, /id/);
  refuses("propose_planr_list", { id: 1 }, /Nothing to change/);
  refuses("propose_planr_list", { id: 2, name: "Money" }, /keeps its name/);
  refuses("propose_planr_list", { id: 7, name: "Money" }, /list with id 7/);
});

// ── Alarms ─────────────────────────────────────────────────────────────────

Deno.test("a new alarm", () => {
  assertEquals(
    ask("propose_planr_alarm", {
      time: "6:30",
      name: "Swim",
      days: [5, 1, 3],
      group: "work",
      snooze: 0,
      sound: "none",
    }),
    {
      action: "add_alarm",
      payload: {
        name: "Swim",
        time: "06:30",
        days: [1, 3, 5],
        groupId: 1,
        snooze: 0,
        sound: "none",
      },
      summary: "New alarm: Swim, 06:30 on Mon, Wed, Fri, in Work",
    },
  );
  assertEquals(
    ask("propose_planr_alarm", { time: "04:15", date: "2027-01-02" }).summary,
    "New alarm: 2 Jan 04:15",
  );
  assertEquals(
    ask("propose_planr_alarm", { time: "04:15", on: false }).summary,
    "New alarm: 04:15, once, turned off",
  );
  assertEquals(
    ask("propose_planr_alarm", { time: "04:15", group: "Trips" }).payload,
    { time: "04:15", group: "Trips" },
  );
  // Today, and it is already late.
  ask("propose_planr_alarm", { time: "00:01", date: "2026-12-26" });
  refuses("propose_planr_alarm", { time: "25:00" }, /time/);
  refuses("propose_planr_alarm", {
    time: "07:00",
    days: [1],
    date: "2027-01-02",
  }, /not both/);
  refuses("propose_planr_alarm", { time: "07:00", days: [0] }, /days/);
  refuses("propose_planr_alarm", { time: "07:00", date: "2025-01-02" }, /over/);
  refuses("propose_planr_alarm", { time: "07:00", volume: 3 }, /volume/);
});

Deno.test("an alarm is changed, switched, skipped or deleted", () => {
  assertEquals(
    ask("propose_planr_alarm_change", {
      id: 1,
      time: "06:45",
      planAfter: true,
      group: "",
    }),
    {
      action: "update_alarm",
      payload: { id: 1, time: "06:45", groupId: null, planAfter: true },
      summary:
        "Change the alarm Early, 07:00 on weekdays: 06:45, no group, show today's plan after: on",
    },
  );
  assertEquals(
    ask("propose_planr_alarm_change", { id: 2, days: [6, 7] }).summary,
    "Change the alarm 30 Dec 09:15: at weekends",
  );
  assertEquals(ask("propose_planr_alarm_change", { id: 5, change: "on" }), {
    action: "set_alarm_enabled",
    payload: { id: 5, on: true },
    summary: "Turn on the alarm: Nap, 15:00, once",
  });
  assertEquals(
    ask("propose_planr_alarm_change", { id: 1, change: "skip_next" }),
    {
      action: "skip_alarm",
      payload: { id: 1, skip: true, date: "2026-12-28" },
      summary: "Skip the alarm once: Early, 28 Dec 07:00",
    },
  );
  assertEquals(
    ask("propose_planr_alarm_change", { id: 4, change: "undo_skip" }),
    {
      action: "skip_alarm",
      payload: { id: 4, skip: false },
      summary: "Let the alarm ring after all: Late, 27 Dec 10:00",
    },
  );
  assertEquals(ask("propose_planr_alarm_change", { id: 1, change: "delete" }), {
    action: "delete_alarm",
    payload: { id: 1 },
    summary: "Delete the alarm: Early, 07:00 on weekdays",
  });
  refuses("propose_planr_alarm_change", { id: 1, change: "on" }, /on already/);
  refuses(
    "propose_planr_alarm_change",
    { id: 5, change: "off" },
    /off already/,
  );
  refuses(
    "propose_planr_alarm_change",
    { id: 2, change: "skip_next" },
    /only once/,
  );
  refuses(
    "propose_planr_alarm_change",
    { id: 3, change: "skip_next" },
    /group Sport is off/,
  );
  refuses(
    "propose_planr_alarm_change",
    { id: 4, change: "skip_next" },
    /skipped already/,
  );
  refuses(
    "propose_planr_alarm_change",
    { id: 1, change: "undo_skip" },
    /isn't skipped/,
  );
  refuses(
    "propose_planr_alarm_change",
    { id: 1, change: "off", time: "06:00" },
    /on its own/,
  );
  refuses("propose_planr_alarm_change", { id: 1 }, /Nothing to change/);
  refuses(
    "propose_planr_alarm_change",
    { id: 8, change: "off" },
    /No alarm with id 8/,
  );
});

Deno.test("alarm groups", () => {
  assertEquals(ask("propose_planr_alarm_group", { name: "Trips" }), {
    action: "add_alarm_group",
    payload: { name: "Trips" },
    summary: "New alarm group: Trips",
  });
  assertEquals(ask("propose_planr_alarm_group", { id: 1, on: false }), {
    action: "set_alarm_group_enabled",
    payload: { id: 1, on: false },
    summary: "Turn off the alarm group: Work, 1 alarm",
  });
  assertEquals(
    ask("propose_planr_alarm_group", { id: 1, name: "Office", on: false }),
    {
      action: "update_alarm_group",
      payload: { id: 1, name: "Office", on: false },
      summary: "Change the alarm group Work: new name Office, turned off",
    },
  );
  assertEquals(ask("propose_planr_alarm_group", { id: 1, delete: true }), {
    action: "delete_alarm_group",
    payload: { id: 1 },
    summary: "Delete the alarm group: Work. Its alarms stay",
  });
  refuses(
    "propose_planr_alarm_group",
    { name: "work" },
    /already a group called Work/,
  );
  refuses("propose_planr_alarm_group", { id: 1, on: true }, /on already/);
  refuses("propose_planr_alarm_group", { on: true }, /name/);
  refuses("propose_planr_alarm_group", { id: 5, on: true }, /group with id 5/);
});

// ── Routines ───────────────────────────────────────────────────────────────

Deno.test("a new routine", () => {
  assertEquals(
    ask("propose_planr_routine", {
      name: "At the office",
      match: "all",
      conditions: [
        { type: "place", place: "office", there: true },
        { type: "time", from: "9:00", to: "18:00", days: [1, 2, 3, 4, 5] },
      ],
      steps: [
        { type: "join_wifi", network: "Office" },
        { type: "sound", mode: "vibrate" },
        { type: "todays_plan" },
      ],
    }),
    {
      action: "add_routine",
      payload: {
        name: "At the office",
        match: "all",
        conditions: [
          { type: "place", place: "Office", there: true },
          { type: "time", from: "09:00", to: "18:00", days: [1, 2, 3, 4, 5] },
        ],
        steps: [
          { type: "join_wifi", network: "Office" },
          { type: "sound", mode: "vibrate" },
          { type: "todays_plan" },
        ],
      },
      summary:
        "New routine: At the office. When you arrive at Office and from 09:00 to 18:00 on weekdays: join Office, vibrate, then show today's plan",
    },
  );
  assertEquals(
    ask("propose_planr_routine", {
      name: "Quiet",
      match: "any",
      conditions: [{ type: "time", at: "22:00" }, { type: "charger" }],
      steps: [
        { type: "do_not_disturb", on: true },
        { type: "brightness", percent: 20 },
        { type: "alarm_group", group: "sport", on: true },
        { type: "message", text: "Sleep well" },
      ],
      on: false,
    }).summary,
    'New routine: Quiet. When it is 22:00, or you plug in the charger: Do Not Disturb on, brightness 20%, all Sport alarms on, then show the message "Sleep well". Turned off',
  );
});

Deno.test("each condition and each step takes its own fields", () => {
  const routine = (
    conditions: Any[],
    steps: Any[] = [{ type: "todays_plan" }],
    match = "any",
  ) => ({
    name: "Test",
    match,
    conditions,
    steps,
  });
  const no = (r: Any, why: RegExp, s?: PlanrSnapshot) =>
    refuses("propose_planr_routine", r, why, s);
  no(routine([]), /conditions/);
  no(routine([{ type: "charger" }], []), /steps/);
  no(routine([{ type: "place" }]), /"place" is missing/);
  no(routine([{ type: "time" }]), /"at", or "from" and "to"/);
  no(
    routine([{ type: "time", at: "07:00", to: "08:00" }]),
    /"at", or "from" and "to"/,
  );
  no(
    routine([{ type: "time", from: "07:00", to: "07:00" }]),
    /ends when it begins/,
  );
  no(routine([{ type: "days" }]), /"days" is missing/);
  no(routine([{ type: "charger", place: "Home" }]), /charger.*"place"/);
  no(routine([{ type: "sunrise" }]), /type/);
  no(routine([{ type: "charger", loud: true }]), /loud/);
  no(routine([{ type: "by_hand" }, { type: "charger" }]), /by_hand.*alone/);
  no(routine([{ type: "charger" }], [{ type: "wifi" }]), /"on" is missing/);
  no(
    routine([{ type: "charger" }], [{ type: "sound", on: true }]),
    /"mode" is missing|"on"/,
  );
  no(
    routine([{ type: "charger" }], [{ type: "alarm_group", on: true }]),
    /"group"/,
  );
  no(
    routine([{ type: "charger" }], [{
      type: "alarm_group",
      group: "Trips",
      on: true,
    }]),
    /no alarm group called Trips/,
  );
  no(routine([{ type: "alarm_stopped", alarmId: 77 }]), /No alarm with id 77/);
  // Two moments never come together.
  const two = [{ type: "time", at: "07:00" }, { type: "alarm_stopped" }];
  no(routine(two, undefined, "all"), /Two moments/);
  ask("propose_planr_routine", routine(two));
  refuses(
    "propose_planr_routine_change",
    { id: 1, match: "all" },
    /Two moments/,
    {
      ...p,
      routines: [{ ...p.routines![0], match: "any", conditions: two }],
    },
  );
  assertEquals(
    ask(
      "propose_planr_routine",
      routine(
        [{ type: "alarm_stopped", alarmId: 1 }, { type: "days", days: [1] }],
        undefined,
        "all",
      ),
    ).summary,
    "New routine: Test. When you stop the alarm Early and on Mon: show today's plan",
  );
});

Deno.test("places, devices and networks are the ones the phone has", () => {
  const routine = (condition: Any, step: Any = { type: "todays_plan" }) => ({
    name: "Test",
    conditions: [condition],
    steps: [step],
  });
  refuses(
    "propose_planr_routine",
    routine({ type: "place", place: "Gym" }),
    /no place called Gym.*Home, Office.*propose_exomaps_place/,
  );
  refuses(
    "propose_planr_routine",
    routine({ type: "device", device: "Car" }),
    /no paired device called Car.*JBL Flip/,
  );
  refuses(
    "propose_planr_routine",
    routine({ type: "charger" }, { type: "connect_device", device: "watch" }),
    /can't play sound|Music can't go to Watch/,
  );
  assertEquals(
    ask(
      "propose_planr_routine",
      routine({ type: "device", device: "watch", connected: false }, {
        type: "connect_device",
        device: "jbl flip",
      }),
    ).payload.steps,
    [{ type: "connect_device", device: "JBL Flip" }],
  );
  // Android tells nobody which networks the phone knows.
  assertEquals(
    ask("propose_planr_routine", routine({ type: "wifi", network: "Cafe" }))
      .summary,
    "New routine: Test. When Cafe Wi-Fi connects: show today's plan",
  );
  // One that a routine uses is known, even when it isn't paired now.
  ask(
    "propose_planr_routine",
    routine({ type: "device", device: "Old Speaker" }),
  );

  const notReady: PlanrSnapshot = {
    ...p,
    routineKit: {
      ...p.routineKit,
      places: { ready: false, why: "Places need ExoMaps on this phone" },
      devices: [],
      devicesWhy: "Bluetooth is off",
    },
  };
  refuses(
    "propose_planr_routine",
    routine({ type: "place", place: "Home" }),
    /can't use places yet: Places need ExoMaps/,
    notReady,
  );
  refuses(
    "propose_planr_routine",
    routine({ type: "device", device: "JBL Flip" }),
    /Bluetooth is off/,
    notReady,
  );

  // Hidden names go through: PLANR looks them up itself.
  const hidden: PlanrSnapshot = {
    ...p,
    sees: { reminders: true, alarms: true, names: false },
    routineKit: { oneTap: [], places: { ready: true } },
  };
  assertEquals(
    ask(
      "propose_planr_routine",
      routine({ type: "place", place: "Gym" }),
      hidden,
    ).payload.conditions,
    [{ type: "place", place: "Gym" }],
  );
  assertEquals(
    ask(
      "propose_planr_routine",
      routine({ type: "place", place: "#1a2b3c4d", there: false }, {
        type: "connect_device",
        device: "#1a2b3c4e",
      }),
      hidden,
    ).summary,
    "New routine: Test. When you leave a place: connect a device",
  );
});

Deno.test("NFC tags and steps on a computer go through ORBTR", () => {
  const routine = (conditions: Any[], steps: Any[], match?: string) => ({
    name: "Work",
    match,
    conditions,
    steps,
  });
  const plan = { type: "todays_plan" };
  const lock = { type: "on_computer", command: "lockPc" };
  const open = (value?: string, command = "openUrl") => ({
    type: "on_computer",
    command,
    value,
  });
  const no = (r: Any, why: RegExp, s?: PlanrSnapshot) =>
    refuses("propose_planr_routine", r, why, s);

  assertEquals(
    ask(
      "propose_planr_routine",
      routine([{ type: "nfc_tag", tag: "desk" }], [
        { type: "sound", mode: "off" },
        open("https://exosynk.com"),
        open("Spotify", "launchApp"),
        lock,
      ]),
    ),
    {
      action: "add_routine",
      payload: {
        name: "Work",
        conditions: [{ type: "nfc_tag", tag: "Desk" }],
        steps: [
          { type: "sound", mode: "off" },
          open("https://exosynk.com"),
          open("Spotify", "launchApp"),
          lock,
        ],
      },
      summary:
        "New routine: Work. When you tap the NFC tag Desk: sound off, then on the computer, open the link https://exosynk.com, then on the computer, open Spotify, then on the computer, lock the screen",
    },
  );
  for (const tag of [undefined, "any", "Any"]) {
    const { payload, summary } = ask(
      "propose_planr_routine",
      routine([{ type: "nfc_tag", tag }], [plan]),
    );
    assertEquals((payload.conditions as Any)[0].tag ?? "any", "any");
    assertMatch(summary, /When you tap any NFC tag: show/);
  }
  no(
    routine([{ type: "nfc_tag", tag: "Kitchen" }], [plan]),
    /no NFC tag called Kitchen.*Desk, 04:B7.*"Tell PLANR"/,
  );
  // PLANR writes any tag out.
  assertEquals(
    ask("propose_planr_routine_change", { id: 1, match: "any" }, {
      ...p,
      routines: [{
        ...p.routines![0],
        conditions: [{ type: "nfc_tag", tag: "any" }, { type: "charger" }],
      }],
    }).summary,
    "Change the routine Leaving home: when you tap any NFC tag, or you plug in the charger",
  );
  // It is over at once, like an alarm.
  no(
    routine([{ type: "nfc_tag" }, { type: "alarm_stopped" }], [plan], "all"),
    /Two moments/,
  );
  ask(
    "propose_planr_routine",
    routine([{ type: "nfc_tag" }, { type: "charger" }], [plan], "all"),
  );

  // Each command with what it needs, and nothing else.
  const tap = [{ type: "nfc_tag" }];
  no(routine(tap, [{ type: "on_computer" }]), /"command" is missing/);
  no(routine(tap, [open("x", "formatDisk")]), /command/);
  no(routine(tap, [open()]), /openUrl.*"value".*link/);
  no(routine(tap, [open(" ", "launchApp")]), /launchApp.*"value".*app/);
  no(routine(tap, [open("https://a.example", "lockPc")]), /lockPc.*"value"/);
  for (const link of ["file:///etc", "exosynk.com", "https://a b", "http://"]) {
    no(routine(tap, [open(link)]), /has to begin with https:\/\//);
  }
  no(routine(tap, [open("https://" + "a".repeat(500))]), /500/);
  assertEquals(
    ask("propose_planr_routine", routine(tap, [open(" http://nas:80 ")]))
      .payload.steps,
    [open("http://nas:80")],
  );

  // Hidden ones stay what they are.
  const signs = ask(
    "propose_planr_routine",
    routine([{ type: "nfc_tag", tag: "#1a2b3c4d" }], [
      open("#1a2b3c4e"),
      open("#1a2b3c4f", "launchApp"),
    ]),
  );
  assertEquals(signs.payload.steps, [
    open("#1a2b3c4e"),
    open("#1a2b3c4f", "launchApp"),
  ]);
  assertEquals(
    signs.summary,
    "New routine: Work. When you tap an NFC tag: on the computer, open a link, then on the computer, open an app",
  );

  // Without ORBTR there is nothing to tap and no computer, except where a routine has them already.
  const alone: PlanrSnapshot = {
    ...p,
    routines: [{
      ...p.routines![0],
      conditions: [{ type: "nfc_tag", tag: "Desk" }],
      steps: [lock],
    }],
    routineKit: {
      ...p.routineKit,
      tags: { ready: false, why: "Tags need ORBTR, which isn't on this phone" },
      computer: { ready: false, why: "Steps on a computer need ORBTR" },
    },
  };
  for (const tag of [undefined, "Kitchen"]) {
    no(
      routine([{ type: "nfc_tag", tag }], [plan]),
      /can't use NFC tags yet: Tags need ORBTR, which isn't on this phone\.$/,
      alone,
    );
  }
  no(
    routine([{ type: "charger" }], [lock]),
    /can't do anything on a computer yet: Steps on a computer need ORBTR\.$/,
    alone,
  );
  ask("propose_planr_routine_change", {
    id: 1,
    conditions: [{ type: "nfc_tag", tag: "desk" }],
    steps: [lock, plan],
  }, alone);
});

Deno.test("a routine is changed, switched, run, stopped or deleted", () => {
  const [home] = p.routines!;
  // Read, one part changed, sent back.
  assertEquals(
    ask("propose_planr_routine_change", {
      id: 1,
      steps: [...home.steps, { type: "bluetooth", on: true }],
    }),
    {
      action: "update_routine",
      payload: {
        id: 1,
        steps: [...home.steps, { type: "bluetooth", on: true }],
      },
      summary:
        "Change the routine Leaving home: Wi-Fi off, then show today's plan, Bluetooth on",
    },
  );
  assertEquals(
    ask("propose_planr_routine_change", {
      id: 1,
      match: "any",
      conditions: home.conditions,
      name: "Out",
    }).summary,
    "Change the routine Leaving home: new name Out, when you leave Home, or on weekdays",
  );
  assertEquals(
    ask("propose_planr_routine_change", { id: 1, putBack: false }).summary,
    "Change the routine Leaving home: put everything back at the end: off",
  );
  assertEquals(ask("propose_planr_routine_change", { id: 1, change: "off" }), {
    action: "set_routine_enabled",
    payload: { id: 1, on: false },
    summary: "Turn off the routine: Leaving home",
  });
  assertEquals(ask("propose_planr_routine_change", { id: 1, change: "run" }), {
    action: "run_routine",
    payload: { id: 1 },
    summary: "Run the routine now: Leaving home",
  });
  assertEquals(ask("propose_planr_routine_change", { id: 3, change: "stop" }), {
    action: "stop_routine",
    payload: { id: 3 },
    summary: "Stop the routine: Bedtime",
  });
  assertEquals(
    ask("propose_planr_routine_change", { id: 2, change: "delete" }),
    {
      action: "delete_routine",
      payload: { id: 2 },
      summary: "Delete the routine: Music",
    },
  );
  refuses(
    "propose_planr_routine_change",
    { id: 1, change: "on" },
    /on already/,
  );
  refuses("propose_planr_routine_change", { id: 2, change: "off" }, /by hand/);
  refuses(
    "propose_planr_routine_change",
    { id: 3, change: "run" },
    /running already/,
  );
  refuses(
    "propose_planr_routine_change",
    { id: 1, change: "stop" },
    /isn't running/,
  );
  refuses(
    "propose_planr_routine_change",
    { id: 1, change: "off", name: "B" },
    /on its own/,
  );
  refuses("propose_planr_routine_change", { id: 1 }, /Nothing to change/);
  refuses(
    "propose_planr_routine_change",
    { id: 9, change: "run" },
    /No routine with id 9/,
  );
  // Its place may be gone from ExoMaps: the routine still has it.
  const moved = {
    ...p,
    routineKit: { ...p.routineKit, places: { ready: true, names: ["Office"] } },
  };
  ask(
    "propose_planr_routine_change",
    { id: 1, conditions: home.conditions },
    moved,
  );
  // The same when its name is hidden, and ExoMaps is gone altogether.
  const signed = [{ type: "place", place: "#1a2b3c4d", there: false }];
  const gone: PlanrSnapshot = {
    ...p,
    sees: { reminders: true, alarms: true, names: false },
    routines: [{ ...home, conditions: signed }],
    routineKit: { places: { ready: false, why: "Places need ExoMaps." } },
  };
  ask("propose_planr_routine_change", {
    id: 1,
    match: "any",
    conditions: signed,
  }, gone);
  refuses(
    "propose_planr_routine_change",
    { id: 1, conditions: [{ type: "place", place: "Home" }] },
    /can't use places yet: Places need ExoMaps\.$/,
    gone,
  );
});

// ── Notes and the look ─────────────────────────────────────────────────────

Deno.test("notes are added, changed and added to", () => {
  assertEquals(
    ask("propose_planr_note", { title: "Plan", body: "First this" }),
    {
      action: "add_note",
      payload: { title: "Plan", body: "First this" },
      summary: "New note: Plan",
    },
  );
  assertEquals(
    ask("propose_planr_note", {
      title: "Shopping",
      items: [{ text: "Milk" }, { text: "Bread", done: true }],
    }),
    {
      action: "add_note",
      payload: {
        title: "Shopping",
        items: [{ text: "Milk" }, { text: "Bread", done: true }],
      },
      summary: "New note: Shopping, 2 items",
    },
  );
  assertEquals(
    ask("propose_planr_note_change", {
      id: 1,
      body: "A bigger boat",
      updatedAt: 100,
    }),
    {
      action: "update_note",
      payload: { id: 1, body: "A bigger boat", updatedAt: 100 },
      summary: "Change the note Ideas: new text",
    },
  );
  assertEquals(ask("propose_planr_note_change", { id: 2, add: "Sun cream" }), {
    action: "append_note",
    payload: { id: 2, text: "Sun cream" },
    summary: "Add to the note Packing: Sun cream",
  });
  assertEquals(
    ask("propose_planr_note_change", { id: 3, title: "Journal" }).payload,
    { id: 3, title: "Journal" },
  );
  assertEquals(ask("propose_planr_note_change", { id: 2, change: "unpin" }), {
    action: "pin_note",
    payload: { id: 2, on: false },
    summary: "Unpin the note: Packing",
  });
  assertEquals(ask("propose_planr_note_change", { id: 1, change: "archive" }), {
    action: "archive_note",
    payload: { id: 1, on: true },
    summary: "Archive the note: Ideas",
  });
  assertEquals(
    ask("propose_planr_note_change", { id: 1, change: "delete" }).summary,
    "Delete the note: Ideas",
  );
  refuses("propose_planr_note", { title: "Empty" }, /`body`.*`items`/);
  refuses("propose_planr_note", {
    title: "Both",
    body: "a",
    items: [{ text: "b" }],
  }, /not both/);
  refuses(
    "propose_planr_note_change",
    { id: 1, body: "A bigger boat" },
    /updatedAt/,
  );
  refuses("propose_planr_note_change", {
    id: 1,
    body: "A bigger boat",
    updatedAt: 90,
  }, /changed since you read it/);
  refuses(
    "propose_planr_note_change",
    { id: 3, body: "Short", updatedAt: 200 },
    /only the beginning/,
  );
  refuses(
    "propose_planr_note_change",
    { id: 1, add: "a", title: "b" },
    /on its own/,
  );
  refuses(
    "propose_planr_note_change",
    { id: 2, change: "pin" },
    /pinned already/,
  );
  refuses("propose_planr_note_change", { id: 1 }, /Nothing to change/);
});

Deno.test("the look", () => {
  assertEquals(ask("propose_planr_look", { theme: "noir", mode: "dark" }), {
    action: "set_look",
    payload: { theme: "noir", mode: "dark" },
    summary: "Change PLANR's look: Noir, dark",
  });
  assertEquals(
    ask("propose_planr_look", { theme: "glass" }).summary,
    "Change PLANR's look: Glass",
  );
  assertEquals(
    ask("propose_planr_look", { mode: "light" }).summary,
    "Change PLANR's look: Classic, light",
  );
  refuses(
    "propose_planr_look",
    { theme: "classic" },
    /looks like that already/,
  );
  refuses("propose_planr_look", {}, /`theme`.*`mode`/);
});

// ── The tools themselves ───────────────────────────────────────────────────

Deno.test("no summary is too long for the phone, nor empty", () => {
  const s = ask("propose_planr_routine", {
    name: "x".repeat(40),
    conditions: [{ type: "charger" }],
    steps: Array.from(
      { length: 20 },
      () => ({ type: "message", text: "y".repeat(200) }),
    ),
  }).summary;
  assert(s.length <= 300, String(s.length));
  assertMatch(s, /…$/);
});

Deno.test("every AI app can read the schemas", () => {
  for (const t of [...PLANR_READS, ...PLANR_SUGGESTS]) {
    const schema = JSON.stringify(z.toJSONSchema(t.input, { io: "input" }));
    // Not all of them know these.
    assert(
      !/"(oneOf|allOf|not|patternProperties)"/.test(schema),
      `${t.name}: ${schema}`,
    );
    assert(t.description.length <= 1000, `${t.name}: ${t.description.length}`);
    assertMatch(t.name, /^(propose_)?planr_[a-z_]+$/);
  }
  const names = [...PLANR_READS, ...PLANR_SUGGESTS].map((t) => t.name);
  assertEquals(names.length, new Set(names).size);
});

Deno.test("every action of PLANR can be suggested", () => {
  const home = p.routines![0];
  const seen = new Set([
    ask("propose_planr_reminder", { title: "A", date: "2027-01-01" }),
    ask("propose_planr_update", { id: 1, title: "B" }),
    ask("propose_planr_update", { id: 1, complete: true }),
    ask("propose_planr_update", { id: 3, complete: false }),
    ask("propose_planr_update", { id: 1, delete: true }),
    ask("propose_planr_list", { name: "B" }),
    ask("propose_planr_list", { id: 1, name: "B" }),
    ask("propose_planr_list", { id: 1, delete: true }),
    ask("propose_planr_alarm", { time: "07:00" }),
    ask("propose_planr_alarm_change", { id: 1, time: "08:00" }),
    ask("propose_planr_alarm_change", { id: 1, change: "off" }),
    ask("propose_planr_alarm_change", { id: 1, change: "skip_next" }),
    ask("propose_planr_alarm_change", { id: 1, change: "delete" }),
    ask("propose_planr_alarm_group", { name: "B" }),
    ask("propose_planr_alarm_group", { id: 1, name: "B" }),
    ask("propose_planr_alarm_group", { id: 1, on: false }),
    ask("propose_planr_alarm_group", { id: 1, delete: true }),
    ask("propose_planr_routine", {
      name: "B",
      conditions: home.conditions,
      steps: home.steps,
    }),
    ask("propose_planr_routine_change", { id: 1, name: "B" }),
    ask("propose_planr_routine_change", { id: 1, change: "off" }),
    ask("propose_planr_routine_change", { id: 1, change: "run" }),
    ask("propose_planr_routine_change", { id: 3, change: "stop" }),
    ask("propose_planr_routine_change", { id: 1, change: "delete" }),
    ask("propose_planr_note", { title: "A", body: "B" }),
    ask("propose_planr_note_change", { id: 1, title: "B" }),
    ask("propose_planr_note_change", { id: 1, add: "B" }),
    ask("propose_planr_note_change", { id: 1, change: "pin" }),
    ask("propose_planr_note_change", { id: 1, change: "archive" }),
    ask("propose_planr_note_change", { id: 1, change: "delete" }),
    ask("propose_planr_look", { theme: "noir" }),
  ].map((s) => s.action));
  assertEquals([...seen].sort(), [...ALL].sort());
});
