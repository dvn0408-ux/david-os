#!/usr/bin/env python3
"""Builds the David OS shortcut files.

Each shortcut is written as an unsigned .shortcut (a binary plist in the old
format) under phone/build/, then signed with the Mac's `shortcuts sign` so it
imports on the Mac and the iPhone. Nothing here is served from git: build/ is
ignored, and DOS Config carries the device key, which this script receives on
standard input from scripts/new-device.sh and never prints.

Usage:
  make.py all        --endpoint URL --device NAME   (key on stdin)   DOS Config and the pack
  make.py config     --endpoint URL --device NAME   (key on stdin)   DOS Config only
  make.py pack                                                        DOS Log, Flush, Ping, Craving, Docked, Undocked (no key)

The queue and the config live in the Shortcuts folder of iCloud Drive, under
DavidOS/. That works on iOS 26, iOS 27 and macOS without the iOS 27 storage
actions. VERIFY on the phone: the airplane test in RUNBOOK 4.7.
"""

import argparse
import plistlib
import sys
import uuid
from pathlib import Path

BUILD = Path(__file__).resolve().parent / "build"
FOLDER = "DavidOS"
# Shortcuts names a saved text file .txt whatever path it is given.
QUEUE = f"{FOLDER}/queue.txt"
DEAD_FOLDER = f"{FOLDER}/dead"
CONFIG = f"{FOLDER}/config.txt"
STAMP = "yyyy-MM-dd'T'HH:mm:ssZZZZZ"  # 2026-12-08T20:31:04+10:00
PACK_VERSION = "1"


# ---------- plist helpers ----------

def uid() -> str:
    return str(uuid.uuid4()).upper()


def token(parts):
    """A text parameter with inline variables.

    parts: a list of plain strings and attachments (dicts from var()/out()/...).
    """
    s = ""
    att = {}
    for p in parts:
        if isinstance(p, str):
            s += p
        else:
            att[f"{{{len(s)}, 1}}"] = p
            s += "￼"
    return {"Value": {"string": s, "attachmentsByRange": att}, "WFSerializationType": "WFTextTokenString"}


def attachment(a):
    """A parameter that is exactly one variable."""
    return {"Value": a, "WFSerializationType": "WFTextTokenAttachment"}


def var(name, *aggr):
    a = {"Type": "Variable", "VariableName": name}
    if aggr:
        a["Aggrandizements"] = list(aggr)
    return a


def out(action_uuid, name, *aggr):
    a = {"Type": "ActionOutput", "OutputUUID": action_uuid, "OutputName": name}
    if aggr:
        a["Aggrandizements"] = list(aggr)
    return a


def shortcut_input(*aggr):
    a = {"Type": "ExtensionInput"}
    if aggr:
        a["Aggrandizements"] = list(aggr)
    return a


def current_date(fmt=STAMP):
    return {"Type": "CurrentDate", "Aggrandizements": [
        {"Type": "WFDateFormatVariableAggrandizement", "WFDateFormat": "Custom", "WFDateFormatString": fmt}]}


def key(name):
    return {"Type": "WFDictionaryValueVariableAggrandizement", "DictionaryKey": name}


def as_dict():
    return {"Type": "WFCoercionVariableAggrandizement", "CoercionItemClass": "WFDictionaryContentItem"}


def as_text():
    return {"Type": "WFCoercionVariableAggrandizement", "CoercionItemClass": "WFStringContentItem"}


def dictionary(items):
    """A dictionary parameter from {key: text-or-token}."""
    rows = []
    for k, v in items.items():
        rows.append({"WFItemType": 0, "WFKey": token([k]), "WFValue": v if isinstance(v, dict) else token([v])})
    return {"Value": {"WFDictionaryFieldValueItems": rows}, "WFSerializationType": "WFDictionaryFieldValue"}


class Builder:
    def __init__(self):
        self.actions = []

    def add(self, ident, params=None, name=None):
        p = dict(params or {})
        p["UUID"] = uid()
        if name:
            p["CustomOutputName"] = name
        self.actions.append({"WFWorkflowActionIdentifier": ident, "WFWorkflowActionParameters": p})
        return p["UUID"]

    # control flow
    # The If action wraps its input one level deeper than every other action.
    def _if(self, condition, input_attachment):
        g = uid()
        self.add("is.workflow.actions.conditional",
                 {"GroupingIdentifier": g, "WFControlFlowMode": 0, "WFCondition": condition,
                  "WFInput": {"Type": "Variable", "Variable": attachment(input_attachment)}})
        return g

    def if_has_value(self, input_attachment):
        return self._if(100, input_attachment)

    def if_no_value(self, input_attachment):
        return self._if(101, input_attachment)

    def otherwise(self, g):
        self.add("is.workflow.actions.conditional", {"GroupingIdentifier": g, "WFControlFlowMode": 1})

    def end_if(self, g):
        self.add("is.workflow.actions.conditional", {"GroupingIdentifier": g, "WFControlFlowMode": 2})

    # Choose from Menu: the opener carries the prompt and the item titles, one
    # case action per item, then a closer, all under one GroupingIdentifier.
    # Keys from WFChooseFromMenuAction in the macOS 26 dyld cache, 8 December.
    def menu(self, prompt, items):
        g = uid()
        self.add("is.workflow.actions.choosefrommenu",
                 {"GroupingIdentifier": g, "WFControlFlowMode": 0, "WFMenuPrompt": prompt,
                  "WFMenuItems": list(items)})
        return g

    def menu_item(self, g, title):
        self.add("is.workflow.actions.choosefrommenu",
                 {"GroupingIdentifier": g, "WFControlFlowMode": 1, "WFMenuItemTitle": title})

    def end_menu(self, g):
        self.add("is.workflow.actions.choosefrommenu", {"GroupingIdentifier": g, "WFControlFlowMode": 2})

    def repeat_each(self, input_attachment):
        g = uid()
        self.add("is.workflow.actions.repeat.each",
                 {"GroupingIdentifier": g, "WFControlFlowMode": 0, "WFInput": attachment(input_attachment)})
        return g

    def end_repeat(self, g):
        self.add("is.workflow.actions.repeat.each", {"GroupingIdentifier": g, "WFControlFlowMode": 2})

    # leaves
    def text(self, parts, name=None):
        return self.add("is.workflow.actions.gettext", {"WFTextActionText": token(parts)}, name)

    def set_var(self, name, input_attachment):
        return self.add("is.workflow.actions.setvariable", {"WFVariableName": name, "WFInput": attachment(input_attachment)})

    def set_var_text(self, name, s):
        """Sets a variable to a plain string, through a Text action."""
        return self.set_var(name, out(self.text([s]), "Text"))

    def add_to_var(self, name, input_attachment):
        return self.add("is.workflow.actions.appendvariable", {"WFVariableName": name, "WFInput": attachment(input_attachment)})

    def get_file(self, path, name=None):
        return self.add("is.workflow.actions.documentpicker.open",
                        {"WFFileStorageService": "iCloud Drive", "WFGetFilePath": path,
                         "WFShowFilePicker": False, "WFFileErrorIfNotFound": False}, name)

    def save_file(self, path, input_attachment):
        return self.add("is.workflow.actions.documentpicker.save",
                        {"WFFileStorageService": "iCloud Drive", "WFFileDestinationPath": path,
                         "WFSaveFileOverwrite": True, "WFAskWhereToSave": False,
                         "WFInput": attachment(input_attachment)})

    def save_file_keep(self, folder, input_attachment):
        """Saves a file into a folder under its own name, never overwriting."""
        return self.add("is.workflow.actions.documentpicker.save",
                        {"WFFileStorageService": "iCloud Drive", "WFFileDestinationPath": folder,
                         "WFSaveFileOverwrite": False, "WFAskWhereToSave": False,
                         "WFInput": attachment(input_attachment)})

    def append_file(self, path, input_attachment):
        # The content is a text field, so it takes an inline token, not a bare
        # attachment: with an attachment the field stays empty and the action
        # writes nothing (found with a probe on macOS 26, 8 December).
        return self.add("is.workflow.actions.file.append",
                        {"WFFileStorageService": "iCloud Drive", "WFFilePath": path,
                         "WFAppendOnNewLine": True, "WFInput": token([input_attachment])})

    def delete_file(self, input_attachment):
        return self.add("is.workflow.actions.file.delete",
                        {"WFInput": attachment(input_attachment), "WFDeleteImmediatelyDelete": True,
                         "WFDeleteFileConfirmDeletion": False})

    def to_dict(self, input_attachment, name=None):
        return self.add("is.workflow.actions.detect.dictionary", {"WFInput": attachment(input_attachment)}, name)

    def dict_value(self, input_attachment, k, name=None):
        return self.add("is.workflow.actions.getvalueforkey",
                        {"WFInput": attachment(input_attachment), "WFDictionaryKey": k,
                         "WFGetDictionaryValueType": "Value"}, name)

    def split_lines(self, input_attachment, name=None):
        return self.add("is.workflow.actions.text.split",
                        {"text": attachment(input_attachment), "WFTextSeparator": "New Lines"}, name)

    def combine(self, input_attachment, sep, name=None):
        return self.add("is.workflow.actions.text.combine",
                        {"text": attachment(input_attachment), "WFTextSeparator": "Custom",
                         "WFTextCustomSeparator": sep}, name)

    def count(self, input_attachment, name=None):
        return self.add("is.workflow.actions.count", {"Input": attachment(input_attachment), "WFCountType": "Items"}, name)

    def post_json(self, url_parts, bearer_parts, body_attachment, name=None):
        return self.add("is.workflow.actions.downloadurl",
                        {"WFURL": token(url_parts), "WFHTTPMethod": "POST", "Advanced": True, "ShowHeaders": True,
                         "WFHTTPBodyType": "File", "WFRequestVariable": attachment(body_attachment),
                         "WFHTTPHeaders": dictionary({
                             "Authorization": token(["Bearer "] + list(bearer_parts)),
                             "Content-Type": "application/json"})}, name)

    def run(self, shortcut_name, input_attachment=None, name=None):
        p = {"WFWorkflowName": shortcut_name,
             "WFWorkflow": {"workflowName": shortcut_name, "isSelfReference": False}}
        if input_attachment is not None:
            p["WFInput"] = attachment(input_attachment)
        return self.add("is.workflow.actions.runworkflow", p, name)

    def show_result(self, parts):
        return self.add("is.workflow.actions.showresult", {"Text": token(parts)})

    def notify(self, title, body_parts):
        return self.add("is.workflow.actions.notification",
                        {"WFNotificationActionTitle": title, "WFNotificationActionBody": token(body_parts),
                         "WFNotificationActionSound": False})

    def stop(self, output_attachment=None):
        p = {"WFNoOutputSurfaceBehavior": "Do Nothing"}
        if output_attachment is not None:
            p["WFOutput"] = attachment(output_attachment)
        return self.add("is.workflow.actions.output", p)

    def now(self, name=None):
        return self.add("is.workflow.actions.date", {"WFDateActionMode": "Current Date"}, name)

    def format_date(self, input_attachment, fmt=STAMP, name=None):
        # The inline "Current Date" token with a custom format renders empty
        # on macOS 26 (seen 8 December), so the stamp is made by two actions.
        # The date goes in under WFDate as an inline token; WFInput leaves the
        # field empty and the output blank (probe 3, 8 December).
        return self.add("is.workflow.actions.format.date",
                        {"WFDate": token([input_attachment]), "WFDateFormatStyle": "Custom",
                         "WFDateFormat": fmt}, name)

    def start_timer(self, minutes):
        # The Clock timer, so the countdown shows with no network. The one
        # parameter of WFStartTimerAction is WFDuration, a quantity field
        # (dyld cache, 8 December). VERIFY on the phone that it asks nothing.
        return self.add("is.workflow.actions.timer.start",
                        {"WFDuration": {"Value": {"Unit": "min", "Magnitude": minutes},
                                        "WFSerializationType": "WFQuantityFieldValue"}})

    def battery_level(self, name=None):
        # "Get Battery Status" on iOS 26: Subject picks what comes out, and
        # "Battery Level" is the percentage as a number. Default output name
        # "Battery State" (dyld cache, 8 December).
        return self.add("is.workflow.actions.getbatterylevel", {"Subject": "Battery Level"}, name)

    def dictionary_action(self, items, name=None):
        return self.add("is.workflow.actions.dictionary", {"WFItems": dictionary(items)}, name)

    def workflow(self, accepts_input, glyph, colour):
        return {
            "WFWorkflowClientVersion": "2605.0.5",
            "WFWorkflowMinimumClientVersion": 900,
            "WFWorkflowMinimumClientVersionString": "900",
            "WFWorkflowIcon": {"WFWorkflowIconStartColor": colour, "WFWorkflowIconGlyphNumber": glyph},
            "WFWorkflowImportQuestions": [],
            "WFWorkflowTypes": [],
            "WFWorkflowInputContentItemClasses": (["WFDictionaryContentItem", "WFStringContentItem"] if accepts_input else []),
            "WFWorkflowOutputContentItemClasses": [],
            "WFWorkflowHasShortcutInputVariables": accepts_input,
            "WFWorkflowHasOutputFallback": False,
            "WFQuickActionSurfaces": [],
            "WFWorkflowActions": self.actions,
        }


BLUE = 4282601983
GREEN = 4292093695
GREY = 4288927399
ORANGE = 4251333119


# ---------- the shortcuts ----------

def dos_config(endpoint: str, device: str, device_key: str):
    """Writes DavidOS/config.json, then checks in with one heartbeat."""
    b = Builder()
    cfg = b.text(['{"endpoint":"', endpoint, '","key":"', device_key, '","device":"', device, '","pack":"', PACK_VERSION, '"}'], "Config")
    b.save_file(CONFIG, out(cfg, "Text"))
    hb = b.text(['{"kind":"heartbeat","payload":{"pack":"', PACK_VERSION, '"}}'], "Check-in")
    b.run("DOS Log", out(hb, "Text"), "Reply")
    b.show_result(["Phone connected. Open David OS, Setup."])
    return b.workflow(False, 59511, BLUE)


def dos_log():
    """Input: text or dictionary {kind, payload}. Queues one event, then flushes."""
    b = Builder()
    ev = b.to_dict(shortcut_input(), "Event")
    kind = b.dict_value(out(ev, "Dictionary"), "kind", "Kind")
    payload = b.dict_value(out(ev, "Dictionary"), "payload", "Payload")
    g = b.if_no_value(out(payload, "Dictionary Value"))
    b.set_var("PayloadJSON", {"Type": "ActionOutput", "OutputUUID": b.text(["{}"], "Empty"), "OutputName": "Text"})
    b.otherwise(g)
    b.set_var("PayloadJSON", out(payload, "Dictionary Value"))
    b.end_if(g)
    when = b.now("Now")
    stamp = b.format_date(out(when, "Date"), STAMP, "Stamp")
    line = b.text(['{"kind":"', out(kind, "Dictionary Value"), '","occurred_at":"', out(stamp, "Formatted Date"),
                   '","payload":', var("PayloadJSON"), '}'], "Line")
    b.append_file(QUEUE, out(line, "Text"))
    reply = b.run("DOS Flush", None, "Reply")
    b.stop(out(reply, "Shortcut Result"))
    return b.workflow(True, 59771, GREEN)


def dos_flush():
    """Posts the queue file as it is, one event per line. Clears it only after
    the server answers with a count. The server does the joining."""
    b = Builder()
    q = b.get_file(QUEUE, "Queue")
    g = b.if_no_value(out(q, "File"))
    b.stop()
    b.end_if(g)
    cfg_file = b.get_file(CONFIG, "Config file")
    cfg = b.to_dict(out(cfg_file, "File"), "Config")
    reply = b.post_json([out(cfg, "Dictionary", key("endpoint"))], [out(cfg, "Dictionary", key("key"))], out(q, "File"), "Reply")
    rd = b.to_dict(out(reply, "Contents of URL"), "Reply dictionary")
    accepted = b.dict_value(out(rd, "Dictionary"), "accepted", "Accepted")
    g3 = b.if_has_value(out(accepted, "Dictionary Value"))
    b.delete_file(out(q, "File"))
    b.stop(out(rd, "Dictionary"))
    b.otherwise(g3)
    err = b.dict_value(out(rd, "Dictionary"), "error", "Error")
    g4 = b.if_has_value(out(err, "Dictionary Value"))
    # The server refused the whole body: park the file so the queue cannot jam.
    b.save_file_keep(DEAD_FOLDER, out(q, "File"))
    b.delete_file(out(q, "File"))
    b.end_if(g4)
    b.stop(out(rd, "Dictionary"))
    b.end_if(g3)
    return b.workflow(False, 59771, GREY)


def dos_ping():
    """A test line, by hand. Excluded from every count on the server."""
    b = Builder()
    ev = b.text(['{"kind":"test.ping","payload":{"note":"DOS Ping"}}'], "Event")
    reply = b.run("DOS Log", out(ev, "Text"), "Reply")
    b.show_result(["Reply: ", out(reply, "Shortcut Result")])
    return b.workflow(False, 59511, ORANGE)


NEEDS = [
    ("Calm", "calm", "A walk, music, a shower, two minutes of slow breathing."),
    ("Escape", "escape", "A book, a podcast walk, a project you care about, time with Ellie."),
    ("Stimulation", "stimulation", "The gym, a hard problem, a sales call, build something."),
    ("Bored", "bored", "The next-thing list. Pick one and start it."),
    ("Reward", "reward", "The reward ladder, not a substance."),
]


def dos_craving():
    """The Action Button. Asks the need and the strength, starts the ten-minute
    timer and shows the replacement banner, then logs the craving. The timer
    and the banner come before DOS Log because a failed post stops DOS Flush,
    and DOS Log and this shortcut with it: offline, the line is already queued
    and the banner already seen. The server's reply, when it has one, is a
    card with his record."""
    b = Builder()
    g = b.menu("What do you need?", [title for title, _, _ in NEEDS])
    for title, need, line in NEEDS:
        b.menu_item(g, title)
        b.set_var_text("Need", need)
        b.set_var_text("Menu", line)
    b.end_menu(g)
    g2 = b.menu("How strong, 1 to 5?", [str(n) for n in range(1, 6)])
    for n in range(1, 6):
        b.menu_item(g2, str(n))
        b.set_var_text("Strength", str(n))
    b.end_menu(g2)
    ev = b.text(['{"kind":"craving.logged","payload":{"need":"', var("Need"), '","intensity":', var("Strength"), "}}"], "Event")
    b.start_timer(10)
    # A banner, not a card: it does not block, so the line is stamped at the
    # press, and online the server's card is the only one to dismiss.
    b.notify("Remember your potential. God's watching.", [var("Menu"), " Ten minutes. The timer is running."])
    reply = b.run("DOS Log", out(ev, "Text"), "Reply")
    rd = b.to_dict(out(reply, "Shortcut Result"), "Reply dictionary")
    show = b.dict_value(out(rd, "Dictionary"), "show", "Show")
    g3 = b.if_has_value(out(show, "Dictionary Value"))  # null when the server has no card
    body = b.dict_value(out(show, "Dictionary Value"), "body", "Body")
    b.show_result(["Remember your potential. God's watching.\n\n", out(body, "Dictionary Value")])
    b.end_if(g3)
    return b.workflow(False, 59511, ORANGE)


def dos_charger(kind):
    """Runs from the charger automation, so it shows nothing. Logs the battery
    level with the event."""
    b = Builder()
    # No battery yet: the schema does not need it, and the way the number
    # renders inside the text is unproven on the phone. The dock line must land.
    ev = b.text(['{"kind":"', kind, '","payload":{}}'], "Event")
    b.run("DOS Log", out(ev, "Text"), "Reply")
    return b.workflow(False, 59511, GREEN)


def write(name, wf):
    BUILD.mkdir(parents=True, exist_ok=True)
    path = BUILD / f"{name}.shortcut"
    with open(path, "wb") as f:
        plistlib.dump(wf, f, fmt=plistlib.FMT_BINARY)
    return path


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("what", choices=["all", "config", "pack"])
    ap.add_argument("--endpoint")
    ap.add_argument("--device")
    a = ap.parse_args()
    written = []
    if a.what in ("all", "config"):
        if not a.endpoint or not a.device:
            sys.exit("config needs --endpoint and --device, and the key on stdin")
        device_key = sys.stdin.readline().strip()
        if len(device_key) < 32:
            sys.exit("no device key on stdin")
        written.append(write("DOS Config", dos_config(a.endpoint, a.device, device_key)))
    if a.what in ("all", "pack"):
        written.append(write("DOS Log", dos_log()))
        written.append(write("DOS Flush", dos_flush()))
        written.append(write("DOS Ping", dos_ping()))
        written.append(write("DOS Craving", dos_craving()))
        written.append(write("DOS Docked", dos_charger("charger.connected")))
        written.append(write("DOS Undocked", dos_charger("charger.disconnected")))
    for p in written:
        print(p.name)


if __name__ == "__main__":
    main()
