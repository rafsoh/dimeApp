#!/usr/bin/env python3
"""Checks the Mac app's connector for AI agents (app/DimeMac/AgentConnector.swift) as an agent uses it.

Signs the built app with the App Store sandbox, starts its executable from this unsandboxed process, and talks MCP to
it: first over the demo's made-up data, then over a real store file, with Dime open at the same time. Signed without a
team, so the iCloud entitlements are left out: those need a provisioning profile.

It saves made-up agents and transactions where Dime keeps its own, so on anyone's Mac it stops before touching anything
if Dime has left any files there, and removes what it made when it ends. AI apps are only set up on a GitHub runner.

Usage: mac_agents.py <Dime.app>
"""
import hashlib
import json
import os
import plistlib
import queue
import re
import shutil
import signal
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
import traceback

try:
    import tomllib
except ImportError:  # Before Python 3.11, as macOS's own is.
    tomllib = None

BUNDLE_ID = "com.rafaelsoh.dime"
GROUP = "group.com.rafaelsoh.dime"
# As macOS names it when it opens the app, so its copies are found too.
APP = os.path.realpath(sys.argv[1])
BINARY = os.path.join(APP, "Contents", "MacOS", "Dime")
HOME = os.path.expanduser("~")
STORE = os.path.join(HOME, "Library", "Group Containers", GROUP, "Main.sqlite")
DEMO = ["-demoData", "empty", "-macDemo", "YES", "-demoGroups"]
failures = []
ON_RUNNER = "GITHUB_ACTIONS" in os.environ
HAS_TEAM = bool(os.environ.get("AGENTS_IDENTITY") and os.environ.get("AGENTS_PROFILE"))
FOLDERS = [os.path.join(HOME, "Library", "Containers", BUNDLE_ID), os.path.dirname(STORE)]
PREFERENCES = [os.path.join(FOLDERS[0], "Data", "Library", "Preferences", BUNDLE_ID), os.path.join(FOLDERS[1], "Library", "Preferences", GROUP)]


def differences(now, before, path=""):
    """What's different between two answers, rather than both in full."""
    if isinstance(now, dict) and isinstance(before, dict):
        return [found for key in {**before, **now} for found in differences(now.get(key), before.get(key), f"{path}.{key}")]
    if isinstance(now, list) and isinstance(before, list) and len(now) == len(before):
        return [found for index, pair in enumerate(zip(now, before)) for found in differences(*pair, f"{path}[{index}]")]
    return [] if now == before else [f"{path}: {before} -> {now}"]


def steady(overview):
    """Without what's worked out from exchange rates, which may arrive while this runs. Each account's own balance stays."""
    return {key: value for key, value in overview.items() if key not in ("net_worth", "left_out_no_exchange_rate")}


def check(name, passed, detail=""):
    print(f"AGENTS {'ok  ' if passed else 'FAIL'} {name}{'' if passed else ': ' + str(detail)[-1500:]}", flush=True)
    if not passed:
        failures.append(name)
    return passed


class Agent:
    """The connector, started as an agent starts it."""

    def __init__(self, arguments=(), key=None):
        environment = {k: v for k, v in os.environ.items() if k != "DIME_KEY"}
        if key:
            environment["DIME_KEY"] = key
        self.errors = tempfile.TemporaryFile()
        self.process = subprocess.Popen([BINARY, "--mcp", *arguments], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=self.errors, env=environment)
        self.lines = queue.Queue()
        threading.Thread(target=lambda: [self.lines.put(line) for line in self.process.stdout], daemon=True).start()
        self.id = 0

    def send(self, message):
        self.process.stdin.write((message if isinstance(message, str) else json.dumps(message)).encode() + b"\n")
        self.process.stdin.flush()

    def receive(self, timeout=90):
        try:
            return json.loads(self.lines.get(timeout=timeout))
        except queue.Empty:
            self.errors.seek(0)
            raise SystemExit(f"AGENTS FAIL no answer, exit code {self.process.poll()}: {self.errors.read().decode(errors='replace')[-3000:]}")

    def request(self, method, params=None):
        self.id += 1
        self.send({"jsonrpc": "2.0", "id": self.id, "method": method, "params": params or {}})
        answer = self.receive()
        assert answer.get("id") == self.id, answer
        return answer

    def start(self):
        answer = self.request("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "check", "version": "1"}})
        self.send({"jsonrpc": "2.0", "method": "notifications/initialized"})
        return answer

    def tool(self, name, /, **arguments):
        result = self.request("tools/call", {"name": name, "arguments": arguments})
        assert "result" in result, (name, result)
        result = result["result"]
        text = result["content"][0]["text"]
        return text if result["isError"] else json.loads(text)

    def stop(self):
        self.process.stdin.close()
        return self.process.wait(timeout=20)


def sign():
    """Without a team, or as a local copy of a release: AGENTS_IDENTITY names a certificate and AGENTS_PROFILE is the path of a
    provisioning profile. Either way it's without the iCloud entitlements, so this copy can't reach anyone's iCloud."""
    entitlements = {"com.apple.security.app-sandbox": True, "com.apple.security.application-groups": [GROUP],
                    "com.apple.security.network.client": True, "com.apple.security.files.user-selected.read-write": True}
    if HAS_TEAM:
        with tempfile.TemporaryFile() as file:
            subprocess.run(["security", "cms", "-D", "-i", os.environ["AGENTS_PROFILE"]], stdout=file, check=True)
            file.seek(0)
            profile = plistlib.load(file)
        allowed = profile["Entitlements"]
        # macOS stops an app at launch if its profile is for other devices or another certificate, as a development or App Store
        # profile is. A Developer ID one is for every Mac.
        valid = subprocess.run(["security", "find-identity", "-v", "-p", "codesigning"], capture_output=True, text=True).stdout.lower()
        chosen = [line for line in valid.splitlines() if os.environ["AGENTS_IDENTITY"].lower() in line]
        certificates = [hashlib.sha1(certificate).hexdigest() for certificate in profile.get("DeveloperCertificates", [])]
        usable = [check("the profile is for every Mac", profile.get("ProvisionsAllDevices") is True, "it isn't, so it's not a Developer ID profile"),
                  check("the profile hasn't expired", profile["ExpirationDate"].timestamp() > time.time(), "it has"),
                  check("exactly one identity matches", len(chosen) == 1, len(chosen)),
                  check("the profile is for that identity", any(c in line for c in certificates for line in chosen), "it's for another certificate")]
        if not all(usable):
            raise SystemExit("AGENTS STOPPED before signing: use the profile inside a Dime that was signed with Developer ID and opens")
        # Only whether it's there: the report is public.
        check("the profile covers the app group", GROUP in allowed.get("com.apple.security.application-groups", []), "it doesn't")
        for name in ("com.apple.application-identifier", "com.apple.developer.team-identifier"):
            entitlements[name] = allowed[name]
        if entitlements["com.apple.application-identifier"].split(".", 1)[1] != BUNDLE_ID:
            raise SystemExit("AGENTS STOPPED: the profile is for another app")
        shutil.copyfile(os.environ["AGENTS_PROFILE"], os.path.join(APP, "Contents", "embedded.provisionprofile"))
    with tempfile.NamedTemporaryFile(suffix=".plist", delete=False) as file:
        plistlib.dump(entitlements, file)
    codesign = ["codesign", "--force", "--timestamp=none", "--sign", os.environ["AGENTS_IDENTITY"] if HAS_TEAM else "-"]
    subprocess.run([*codesign, "--deep", APP], check=True)
    subprocess.run([*codesign, "--entitlements", file.name, APP], check=True)
    shown = subprocess.run(["codesign", "-d", "--entitlements", "-", APP], capture_output=True, text=True)
    signed = shown.stdout + shown.stderr
    check("the app is signed with the sandbox", "app-sandbox" in signed)
    if "icloud" in signed.lower() or "ubiquity" in signed.lower():
        raise SystemExit("AGENTS STOPPED: this copy could reach iCloud")


def demo():
    agent = Agent(DEMO, key="demo")
    started = agent.start()["result"]
    check("starts from an unsandboxed process", started["serverInfo"]["name"] == "dime", started)
    check("agrees on the client's version", started["protocolVersion"] == "2025-06-18", started)
    check("is in the sandbox", os.path.isdir(os.path.join(HOME, "Library", "Containers", BUNDLE_ID)))
    check("answers an unknown method", agent.request("server/discover").get("error", {}).get("code") == -32601)
    agent.send("not json")
    check("answers what isn't JSON", agent.receive()["error"]["code"] == -32700)
    tools = agent.request("tools/list")["result"]["tools"]
    check("lists its tools, all read only", len(tools) == 6 and all(t["annotations"]["readOnlyHint"] for t in tools), tools)

    overview = agent.tool("get_overview")
    print(json.dumps(overview, indent=1, ensure_ascii=False)[:3000])
    check("overview", overview["primary_currency"] == "USD" and {"Card", "Cash", "Travel"} <= {a["name"] for a in overview["accounts"]}, overview)
    travel = next(a for a in overview["accounts"] if a["name"] == "Travel")
    check("an account keeps its own currency", (travel["currency"], travel["balance"]) == ("JPY", 150000), travel)

    everything = agent.tool("search_transactions", limit=3)
    print(json.dumps(everything, indent=1, ensure_ascii=False))
    check("search pages", len(everything["transactions"]) == 3 and everything["next_offset"] == 3 and everything["total_count"] > 100, everything)
    spending = agent.tool("summarize_transactions")
    print(json.dumps(spending, indent=1, ensure_ascii=False)[:2000])
    check("a summary adds up", abs(sum(g["total"] for g in spending["groups"]) - spending["total"]) < 0.05, spending)
    check("search and summary agree", everything["total_spent"] == spending["total"], (everything["total_spent"], spending["total"]))
    months = agent.tool("summarize_transactions", group_by="month")
    check("months add up to the same", abs(sum(g["total"] for g in months["groups"]) - spending["total"]) < 0.05, months)
    check("this month matches the overview", months["groups"][-1]["total"] == overview["this_month"]["spent"], (months["groups"][-1], overview["this_month"]))
    food = agent.tool("search_transactions", categories=["food"], limit=200, sort="largest")
    amounts = [t["amount"] for t in food["transactions"]]
    check("a category, whatever its capitals", amounts and all(t["category"] == "Food" for t in food["transactions"]), food)
    check("largest first", amounts == sorted(amounts, reverse=True), amounts)
    grouped = agent.tool("summarize_transactions", categories=["Eating & drinking"])
    check("a group means its categories", {g["name"] for g in grouped["groups"]} == {"Food", "Groceries", "Coffee"}, grouped)
    transfers = agent.tool("search_transactions", type="transfer")
    check("a transfer is one row with both accounts", transfers["total_spent"] == 0 and all(t["from_account"] and t["to_account"] for t in transfers["transactions"]), transfers)
    found = agent.tool("search_transactions", text="thai")
    check("search by words", [t["name"] for t in found["transactions"]] == ["Thai with Mia"], found)

    budgets = agent.tool("get_budgets")
    print(json.dumps(budgets, indent=1, ensure_ascii=False)[:1500])
    check("budgets", {b["kind"] for b in budgets["budgets"]} == {"overall", "group", "category"}
          and all(abs(b["amount"] - b["spent"] - b["left"]) < 0.02 for b in budgets["budgets"]), budgets)
    goals = agent.tool("get_goals_and_debts")
    print(json.dumps(goals, indent=1, ensure_ascii=False))
    # The car loan's payment logged a month's interest as well: 20,000 at 3.2% a year.
    check("goals and debts", len(goals["goals"]) == 2 and {d["name"]: d["owed"] for d in goals["debts"]} == {"Car loan": 12453.33, "Study loan": 5800}, goals)
    check("recurring", "recurring" in agent.tool("get_recurring"))

    for name, arguments, words in [("search_transactions", {"categories": ["Nope"]}, "no category"), ("search_transactions", {"accounts": ["Nope"]}, "no account"),
                                   ("search_transactions", {"from": "31/12/2026"}, "date"), ("search_transactions", {"from": "2026-02-31"}, "date"),
                                   ("search_transactions", {"limit": "many"}, "number"), ("summarize_transactions", {"group_by": "mood"}, "one of")]:
        answer = agent.tool(name, **arguments)
        check(f"explains {arguments}", isinstance(answer, str) and words in answer, answer)
    check("ends when the agent does", agent.stop() == 0)

    writes()

    for key in (None, "wrong"):
        agent = Agent(DEMO, key=key)
        agent.start()
        check(f"refuses {'no key' if key is None else 'a wrong key'}", "doesn't have access" in str(agent.tool("get_overview")))
        agent.stop()


def writes():
    """Adding and editing, over the demo's data in memory."""
    agent = Agent(DEMO, key="demo")
    agent.start()
    check("an agent that may only read isn't offered more", len(agent.request("tools/list")["result"]["tools"]) == 6)
    check("and is refused", "not change it" in str(agent.tool("add_transactions", transactions=[{"amount": 1}])))
    agent.stop()

    agent = Agent(DEMO, key="demo-write")
    agent.start()
    tools = agent.request("tools/list")["result"]["tools"]
    check("one that may write is offered the rest", len(tools) == 15 and all(t["annotations"]["readOnlyHint"] is (t["name"][:4] in ("get_", "sear", "summ", "chec")) for t in tools), tools)
    before = agent.tool("get_overview")["transaction_count"]
    added = agent.tool("add_transactions", transactions=[
        {"name": "Agent lunch", "amount": 12.5, "category": "food", "account": "Card", "date": "2026-12-01"},
        {"name": "Agent transfer", "amount": 20, "type": "transfer", "account": "Card", "to_account": "Cash"}])
    check("adds an expense and a transfer", isinstance(added, dict) and len(added["added"]) == 2 and agent.tool("get_overview")["transaction_count"] == before + 2, added)
    lunch = agent.tool("search_transactions", text="Agent lunch")["transactions"][0]
    check("as asked", (lunch["amount"], lunch["category"], lunch["account"], lunch["date"]) == (12.5, "Food", "Card", "2026-12-01 12:00"), lunch)
    transfer = agent.tool("search_transactions", text="Agent transfer")["transactions"][0]
    check("a transfer can't be edited", "only be edited in Dime" in str(agent.tool("edit_transactions", changes=[{"id": transfer["id"], "version": transfer["version"], "amount": 5}])))
    edit = {"id": lunch["id"], "version": lunch["version"], "amount": 14, "name": "Agent dinner"}
    edited = agent.tool("edit_transactions", changes=[edit])
    dinner = agent.tool("search_transactions", text="Agent dinner")["transactions"]
    check("edits", isinstance(edited, dict) and dinner and dinner[0]["amount"] == 14 and dinner[0]["category"] == "Food", (edited, dinner))
    check("refuses an edit of what changed since", "changed since" in str(agent.tool("edit_transactions", changes=[edit])))
    for wrong, words in [({"amount": -5}, "more than 0"), ({"amount": 5, "category": "Nope"}, "no expense category"), ({"amount": 5, "account": "Nope"}, "no open account"),
                         ({"amount": 5, "name": "a\nb"}, "one line"), ({"amount": 5, "date": "yesterday"}, "date must"), ({"amount": "5"}, "right kind"), ({"amount": 5, "note": "x"}, "can't be set")]:
        answer = agent.tool("add_transactions", transactions=[{"amount": 1, "name": "Fine"}, wrong])
        check(f"refuses {wrong}", isinstance(answer, str) and words in answer, answer)
    check("and adds none of that request", agent.tool("search_transactions", text="Fine")["total_count"] == 0)
    check("more than 200 at once is refused", "At most 200" in str(agent.tool("add_transactions", transactions=[{"amount": 1}] * 201)))
    # In this demo the person says no to everything.
    dinner = dinner[0]
    before = agent.tool("get_overview")
    for name, arguments in [("add_transactions", {"transactions": [{"amount": 1}] * 11}), ("add_transactions", {"transactions": [{"amount": 1, "repeats": "month"}]}),
                            ("delete_transactions", {"transactions": [{"id": dinner["id"], "version": dinner["version"]}]}), ("set_budget", {"for": "Food", "amount": 321}),
                            ("delete_budget", {"for": "overall"}), ("set_goal", {"name": "Agent goal", "target": 500}), ("set_debt", {"name": "Agent debt", "owed": 500})]:
        answer = agent.tool(name, **arguments)
        check(f"{name} waits for a yes", "user said no" in str(answer), answer)
    check("and nothing changed after a no", steady(agent.tool("get_overview")) == steady(before))
    for _ in range(4):
        agent.tool("add_transactions", transactions=[{"amount": 1}] * 10)
    check("more than 50 an hour waits for a yes", "user said no" in str(agent.tool("add_transactions", transactions=[{"amount": 1}] * 10)))
    check("a made-up request can't be checked", "no such request" in str(agent.tool("check_request", request_id="6B1F0D1C-0000-4000-8000-000000000001")))
    agent.stop()

    # With full access nothing waits, however much it is.
    agent = Agent(DEMO, key="demo-full")
    agent.start()
    many = agent.tool("add_transactions", transactions=[{"name": "Agent free", "amount": 1}] * 120)
    check("full access adds many without asking", isinstance(many, dict) and len(many["added"]) == 120, many)
    found = agent.tool("search_transactions", text="Agent free", limit=200)["transactions"]
    gone = agent.tool("delete_transactions", transactions=[{"id": t["id"], "version": t["version"]} for t in found])
    check("and deletes without asking", gone == {"deleted": 120}, gone)
    check("and changes a budget without asking", agent.tool("set_budget", **{"for": "Food", "amount": 321}) == {"saved": True})
    agent.stop()

    setup_files()


def setup_files():
    """How Connect adds Dime to an agent's settings: only its own entry changes."""
    agent = Agent(DEMO, key="demo")
    agent.start()
    edit = lambda text, toml=False: agent.tool("edit_setup", text=text, toml=toml)["text"]
    for name, text in [("an empty file", ""), ("an empty object", "{}"), ("no servers", '{"a": 0.1, "b": {"mcpServers": 1}, "c": "}\\"{"}'),
                       ("another server", '{\n  "x": [1, {"y": 2}],\n  "mcpServers": {"other": {"command": "z"}}\n}\n'), ("no other server", '{"mcpServers": {}, "z": null}'),
                       ("an older Dime", '{"mcpServers": {"dime": {"command": "old", "env": {"A": "}"}}, "other": {}}, "é": "ü"}')]:
        made = edit(text)
        try:
            before, after = json.loads(text or "{}"), json.loads(made)
            dime = after["mcpServers"].pop("dime")
            before.setdefault("mcpServers", {}).pop("dime", None)
            check(f"connects over {name}", before == after and dime["env"] == {"DIME_KEY": "k"} and dime["command"] == BINARY, made)
        except ValueError:
            check(f"connects over {name}", False, made)
    for text in ("{", "[]", '{"mcpServers": []}'):
        check(f"leaves {text} alone", edit(text) == "refused")
    old = 'model = "x"\n\n[mcp_servers.dime]\ncommand = "old"\n[mcp_servers.dime.env]\nA = "1"\n\n[mcp_servers.other]\ncommand = "z"\n'
    if not tomllib:
        print("AGENTS NOT CHECKED: Codex's settings, which needs Python 3.11", flush=True)
    for name, text in (("an older Dime", old), ("an empty one", "")) if tomllib else ():
        made = tomllib.loads(edit(text, True))
        before = tomllib.loads(text)
        dime = made["mcp_servers"].pop("dime")
        before.setdefault("mcp_servers", {}).pop("dime", None)
        check(f"connects Codex over {name}", made == before and dime == {"command": BINARY, "args": ["--mcp"], "env": {"DIME_KEY": "k"}}, made)
    check("leaves Codex settings written another way alone", edit("mcp_servers = { a = {} }", True) == "refused")
    agent.stop()


def allowed():
    """What needs the person's yes, in a demo where they say yes, and Undo for each."""
    agent = Agent([*DEMO, "-demoAnswer", "yes"], key="demo-write")
    agent.start()
    overview = lambda: steady(agent.tool("get_overview"))
    # Only in this build, over the demo's data: as clicking Undo on the newest change in Settings.
    undo = lambda: agent.tool("undo_newest")

    before = overview()
    many = agent.tool("add_transactions", transactions=[{"name": f"Agent bulk {n}", "amount": 1} for n in range(30)])
    check("adds many at once", isinstance(many, dict) and len(many["added"]) == 30, many)
    found = agent.tool("search_transactions", text="Agent bulk", limit=100)["transactions"]
    refs = [{"id": t["id"], "version": t["version"]} for t in found]
    edited = agent.tool("edit_transactions", changes=[{**ref, "category": "Food"} for ref in refs])
    check("edits many at once", isinstance(edited, dict) and all(t.get("category") == "Food" for t in agent.tool("search_transactions", text="Agent bulk", limit=100)["transactions"]), edited)
    check("undoes that", undo() == {"undone": True} and not any(t.get("category") == "Food" for t in agent.tool("search_transactions", text="Agent bulk", limit=100)["transactions"]))
    check("undoes adding them", undo() == {"undone": True} and overview() == before, differences(overview(), before))

    transfer = agent.tool("search_transactions", type="transfer")["transactions"][0]
    expense = agent.tool("search_transactions", text="thai")["transactions"][0]
    gone = agent.tool("delete_transactions", transactions=[{"id": t["id"], "version": t["version"]} for t in (transfer, expense)])
    check("deletes an expense and a transfer", gone == {"deleted": 2} and agent.tool("search_transactions", text="thai")["total_count"] == 0, gone)
    check("puts both back", undo() == {"undone": True} and overview() == before
          and agent.tool("search_transactions", type="transfer")["transactions"][0] == transfer and agent.tool("search_transactions", text="thai")["transactions"][0] == expense, differences(overview(), before))

    # Dated today in so many words, which must still be the same plan when the person says yes.
    repeating = agent.tool("add_transactions", transactions=[{"name": "Agent gym", "amount": 30, "date": before["today"], "repeats": "week", "repeat_every": 2}])
    listed = [r for r in agent.tool("get_recurring")["recurring"] if r["name"] == "Agent gym"]
    print(json.dumps(listed), flush=True)
    check("adds one that repeats", isinstance(repeating, dict) and len(listed) == 1, (repeating, listed))
    ref = {"id": listed[0]["id"], "version": listed[0]["version"]}
    check("a repeating one is stopped before it's deleted", "stop_recurring first" in str(agent.tool("delete_transactions", transactions=[ref])))
    stopped = agent.tool("stop_recurring", transactions=[ref])
    recurring = lambda: [r["name"] for r in agent.tool("get_recurring")["recurring"]]
    check("stops it", stopped == {"stopped": 1} and "Agent gym" not in recurring(), stopped)
    check("undoes stopping it", undo() == {"undone": True} and "Agent gym" in recurring())
    check("undoes adding it", undo() == {"undone": True} and "Agent gym" not in recurring())
    check("doesn't repeat from the past", "today or later" in str(agent.tool("add_transactions", transactions=[{"amount": 1, "repeats": "day", "date": "2025-01-01"}])))

    budgets = agent.tool("get_budgets")
    for target in ("Overall", "Food", "Shopping"):
        saved = agent.tool("set_budget", **{"for": target, "amount": 777, "period": "week"})
        now = agent.tool("get_budgets")["budgets"]
        check(f"saves a budget for {target}", saved == {"saved": True} and any(b["amount"] == 777 for b in now), (saved, now))
        check("and undoes it", undo() == {"undone": True} and agent.tool("get_budgets") == budgets, agent.tool("get_budgets"))
    removed = agent.tool("delete_budget", **{"for": "Overall"})
    check("deletes a budget", removed == {"deleted": 1} and not any(b["kind"] == "overall" for b in agent.tool("get_budgets")["budgets"]), removed)
    check("and puts it back", undo() == {"undone": True} and agent.tool("get_budgets") == budgets, (agent.tool("get_budgets"), budgets))

    savings = agent.tool("get_goals_and_debts")
    goal = savings["goals"][0]["name"]
    for name, arguments in [("set_goal", {"name": "Agent goal", "target": 500, "saved": 50}), ("set_goal", {"name": goal, "target": 4321, "new_name": "Agent renamed"}),
                            ("set_debt", {"name": "Agent debt", "owed": 900, "interest_rate": 5, "monthly_payment": 40}), ("set_debt", {"name": "Car loan", "monthly_payment": 444})]:
        saved = agent.tool(name, **arguments)
        now = agent.tool("get_goals_and_debts")
        check(f"{name} {arguments['name']}", saved == {"saved": True} and now != savings, (saved, now))
        check("and undoes it", undo() == {"undone": True} and agent.tool("get_goals_and_debts") == savings, (agent.tool("get_goals_and_debts"), savings))
    check("a goal isn't a debt", "another kind" in str(agent.tool("set_debt", name=goal, monthly_payment=5)))
    check("everything is as it was", overview() == before, differences(overview(), before))
    agent.stop()


def save_agents(agents):
    data = json.dumps(agents).encode().hex()
    domain = os.path.join(HOME, "Library", "Containers", BUNDLE_ID, "Data", "Library", "Preferences", BUNDLE_ID)
    subprocess.run(["defaults", "write", domain, "macAgents", "-data", data], check=True)


def add_expense(note, amount):
    """Straight into the file, as another process of Dime's would."""
    store = sqlite3.connect(STORE, timeout=20)
    with store:
        entity, last = store.execute("SELECT Z_ENT, Z_MAX FROM Z_PRIMARYKEY WHERE Z_NAME = 'Transaction'").fetchone()
        now = time.time() - 978307200 - 60
        store.execute("INSERT INTO ZTRANSACTION (Z_PK, Z_ENT, Z_OPT, ZAMOUNT, ZCURRENCYCODE, ZDATE, ZDAY, ZINCOME, ZNOTE, ZRECURRINGTYPE) VALUES (?, ?, 1, ?, 'USD', ?, ?, 0, ?, 0)",
                      (last + 1, entity, amount, now, now, note))
        store.execute("UPDATE Z_PRIMARYKEY SET Z_MAX = ? WHERE Z_ENT = ?", (last + 1, entity))
    store.close()


def print_crash():
    """Where the app stopped, from the report macOS wrote a moment ago."""
    reports = os.path.join(HOME, "Library", "Logs", "DiagnosticReports")
    found = [os.path.join(reports, name) for name in (os.listdir(reports) if os.path.isdir(reports) else []) if name.startswith("Dime-") and name.endswith(".ips")]
    found = [path for path in found if time.time() - os.path.getmtime(path) < 300]
    if not found:
        return print("AGENTS no crash report", flush=True)
    with open(max(found, key=os.path.getmtime)) as file:
        report = json.loads(file.read().split("\n", 1)[1])
    print("AGENTS crash:", report.get("termination"), report.get("asi"), flush=True)
    for frame in report["threads"][report.get("faultingThread", 0)]["frames"][:25]:
        print("AGENTS  ", report["usedImages"][frame["imageIndex"]].get("name"), frame.get("symbol"), flush=True)


def real_store():
    key = "dime_check"
    save_agents([{"id": "6B1F0D1C-0000-4000-8000-000000000001", "name": "Check", "keyHash": hashlib.sha256(key.encode()).hexdigest(), "canWrite": True}])

    if not os.path.exists(STORE):
        agent = Agent(key=key)
        agent.start()
        check("says to open Dime first", "open Dime once" in str(agent.tool("get_overview")))
        agent.stop()

    subprocess.run(["defaults", "write", PREFERENCES[1], "macOnboardingDone", "-bool", "YES"], check=True)
    # Asking for the iCloud account without the iCloud entitlement stops the app, so this one doesn't sync. Saved, not
    # given as an argument: an argument is text, and the app only takes a Boolean.
    subprocess.run(["defaults", "write", PREFERENCES[1], "iCloudSyncEnabled", "-bool", "NO"], check=True)
    log = tempfile.TemporaryFile()
    # Says yes by itself after 50 seconds, longer than an agent waits for one answer. Only a Debug build can.
    dime = subprocess.Popen([BINARY, "-agentsAnswer", "50"], stdout=log, stderr=log)
    try:
        for _ in range(90):
            if os.path.exists(STORE):
                break
            time.sleep(1)
        time.sleep(8)
        if not check("Dime made its store", os.path.exists(STORE) and dime.poll() is None, dime.poll()):
            log.seek(0)
            print(log.read().decode(errors="replace")[-4000:], flush=True)
            print_crash()
            return
        agent = Agent(key=key)
        agent.start()
        before = agent.tool("search_transactions")
        check("reads the store while Dime is open", isinstance(before, dict), before)
        add_expense("Written by the check", 12.34)
        after = agent.tool("search_transactions", text="Written by the check")
        check("sees what was added since it started", isinstance(after, dict) and after["total_spent"] == 12.34, after)
        dimes = lambda: subprocess.run(["pgrep", "-f", "^" + re.escape(BINARY) + "( -agentsAnswer 50)?$"], capture_output=True, text=True).stdout.split()
        running = dimes()
        added = agent.tool("add_transactions", transactions=[{"name": "Through the app", "amount": 3.21}])
        check("the open app adds it", isinstance(added, dict), added)
        check("and it's in the store", agent.tool("search_transactions", text="Through the app")["total_spent"] == 3.21)
        check("without starting another Dime", dimes() == running, (running, dimes()))
        through = agent.tool("search_transactions", text="Through the app")["transactions"][0]
        asked = agent.tool("delete_transactions", transactions=[{"id": through["id"], "version": through["version"]}])
        check("deleting waits for the person", isinstance(asked, dict) and asked.get("status") == "waiting_for_user", asked)
        check("and nothing is deleted meanwhile", agent.tool("search_transactions", text="Through the app")["total_count"] == 1)
        if isinstance(asked, dict):
            answered = agent.tool("check_request", request_id=asked["request_id"])
            check("once they say yes, it's deleted", answered == {"deleted": 1} and agent.tool("search_transactions", text="Through the app")["total_count"] == 0, answered)
        left = [name for name in os.listdir(os.path.join(os.path.dirname(STORE), "Agents")) if not name.endswith(".lock")]
        check("no request is left behind", not left, left)
        forged = os.path.join(os.path.dirname(STORE), "Agents", "6B1F0D1C-0000-4000-8000-0000000000AA.request")
        with open(forged, "w") as file:
            json.dump({"agent": "6B1F0D1C-0000-4000-8000-000000000001", "body": "e30=", "signature": "AAAA"}, file)
        time.sleep(3)
        check("a forged request is dropped", not os.path.exists(forged) and not os.path.exists(forged.replace(".request", ".answer")))
        check("Dime is still running", dime.poll() is None)
    finally:
        dime.terminate()
        dime.wait(timeout=30)
    check("reads the store with Dime closed", agent.tool("search_transactions", text="Written by the check")["total_count"] == 1)

    # A Dime that macOS opens, rather than this terminal, has to be allowed into its own app group. Without a team's signature
    # and profile, macOS asks the person first ("would like to access data from other apps") and Dime waits for the answer.
    if HAS_TEAM:
        started = time.time()
        added = agent.tool("add_transactions", transactions=[{"name": "With Dime closed", "amount": 4.56}])
        print(f"AGENTS answered after {time.time() - started:.1f} seconds", flush=True)
        check("adds with Dime closed", isinstance(added, dict), added)
        check("by opening one Dime", len(dimes()) == 1, dimes())
        time.sleep(2)
        front = subprocess.run(["lsappinfo", "info", "-only", "name", subprocess.run(["lsappinfo", "front"], capture_output=True, text=True).stdout.strip()], capture_output=True, text=True).stdout
        check("in the background", "Dime" not in front, front)
        for process in dimes():
            os.kill(int(process), signal.SIGTERM)
        check("and it's in the store once", agent.tool("search_transactions", text="With Dime closed")["total_count"] == 1)
    else:
        print("AGENTS NOT CHECKED: adding with Dime closed, which needs a build signed by a team", flush=True)

    save_agents([])
    time.sleep(1)
    check("a removed agent is refused straight away", "doesn't have access" in str(agent.tool("get_overview")))
    agent.stop()
    agent = Agent(["-macAgents", "<" + json.dumps([{"id": "6B1F0D1C-0000-4000-8000-000000000001", "name": "x", "keyHash": hashlib.sha256(b"x").hexdigest()}]).encode().hex() + ">"], key="x")
    agent.start()
    check("a launch argument can't let itself in", "doesn't have access" in str(agent.tool("get_overview")))
    agent.stop()


def clients():
    """The agents' own programs, where they're installed: whether they connect, which needs no account."""
    server = [BINARY, "--mcp", *DEMO]
    if shutil.which("claude"):
        subprocess.run(["claude", "mcp", "add", "--env", "DIME_KEY=demo", "--scope", "user", "dime", "--", *server], check=False)
        # Claude Code only starts connectors from a folder the person has trusted.
        folder = os.path.realpath(tempfile.mkdtemp())
        settings = os.path.join(HOME, ".claude.json")
        if "GITHUB_ACTIONS" in os.environ:
            with open(settings) as file:
                saved = json.load(file)
            saved.setdefault("projects", {})[folder] = {"hasTrustDialogAccepted": True}
            with open(settings, "w") as file:
                json.dump(saved, file)
        listed = subprocess.run(["claude", "mcp", "list"], capture_output=True, text=True, timeout=120, cwd=folder)
        check("Claude Code connects", "Connected" in listed.stdout, listed.stdout + listed.stderr)
    if shutil.which("codex"):
        added = subprocess.run(["codex", "mcp", "add", "dime", "--env", "DIME_KEY=demo", "--", *server], capture_output=True, text=True)
        listed = subprocess.run(["codex", "mcp", "get", "dime"], capture_output=True, text=True, timeout=120)
        check("Codex saves it", BINARY in listed.stdout, added.stderr + listed.stdout + listed.stderr)


def our_dimes():
    """Copies of the app being checked, by its full path. Never another Dime."""
    found = subprocess.run(["pgrep", "-f", "^" + re.escape(BINARY)], capture_output=True, text=True).stdout.split()
    return [int(process) for process in found]


def clean_up():
    """Takes away what this made: neither folder was there before."""
    for process in our_dimes():
        os.kill(process, signal.SIGTERM)
    time.sleep(3)
    for folder in FOLDERS:
        shutil.rmtree(folder, ignore_errors=True)
    print("AGENTS left behind:", [folder for folder in FOLDERS if os.path.exists(folder)] or "nothing", flush=True)


if not ON_RUNNER:
    there = [folder for folder in FOLDERS if os.path.lexists(folder)]
    if there:
        raise SystemExit(f"AGENTS STOPPED before touching anything: Dime already has files on this Mac, in {there}")
try:
    sign()
    # One that breaks doesn't keep the others from being checked.
    for part in (demo, allowed, *([clients] if ON_RUNNER else []), real_store):
        try:
            part()
        except Exception:
            check(f"{part.__name__} ran to its end", False, traceback.format_exc())
finally:
    if not ON_RUNNER:
        clean_up()
print(f"AGENTS DONE: {len(failures)} failed {failures}")
sys.exit(1 if failures else 0)
