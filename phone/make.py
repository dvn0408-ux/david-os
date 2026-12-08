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
  make.py pack                                                        the pack: every shortcut in PACK (no key)
  make.py probe                                                       DOS Probe 5, a Mac test of dictionaries and dates

The queue and the config live in the Shortcuts folder of iCloud Drive, under
DavidOS/. That works on iOS 26, iOS 27 and macOS without the iOS 27 storage
actions. Bet 1 (offline queue) passed on the phone on 8 December.

Free text (dictation, a bank alert, a Wallet line) never goes into JSON by
string concatenation: it is put in a Dictionary action, whose rendering as
text escapes quotes and newlines, and the dictionary is inlined into the
event line. That is the same path every payload already takes inside DOS Log.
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


def prop(name):
    """Get Details of the item, inline: one named property of a content item
    (a Wallet transaction's Merchant, for example). The aggrandizement type is
    in the macOS 26 dyld cache (9 December); the property names a Wallet
    transaction offers are VERIFY on the phone."""
    return {"Type": "WFPropertyVariableAggrandizement", "PropertyName": name}


class Num:
    """A dictionary value typed as a number (WFItemType 3), so it lands in the
    JSON as 12, not "12"."""
    def __init__(self, parts):
        self.parts = parts


def dictionary(items):
    """A dictionary parameter from {key: text-or-token-or-Num}.

    Item types: 0 text, 3 number. Nested dictionaries are not used: a payload
    dictionary is inlined into the event text instead."""
    rows = []
    for k, v in items.items():
        if isinstance(v, Num):
            rows.append({"WFItemType": 3, "WFKey": token([k]), "WFValue": token(v.parts)})
        else:
            rows.append({"WFItemType": 0, "WFKey": token([k]), "WFValue": v if isinstance(v, dict) else token([v])})
    return {"Value": {"WFDictionaryFieldValueItems": rows}, "WFSerializationType": "WFDictionaryFieldValue"}


# "Receive Any input": the classes Shortcuts lists when a shortcut accepts
# everything, so an automation can hand over a Wallet transaction, an alarm or
# a notification whole. Which class the iOS 27 triggers actually pass is
# VERIFY on the phone (RUNBOOK 4.3).
ANY_INPUT = ["WFAppStoreAppContentItem", "WFArticleContentItem", "WFContactContentItem", "WFDateContentItem",
             "WFEmailAddressContentItem", "WFFolderContentItem", "WFGenericFileContentItem", "WFImageContentItem",
             "WFiTunesProductContentItem", "WFLocationContentItem", "WFDCMapsLinkContentItem", "WFAVAssetContentItem",
             "WFPDFContentItem", "WFPhoneNumberContentItem", "WFRichTextContentItem", "WFSafariWebPageContentItem",
             "WFStringContentItem", "WFURLContentItem", "WFNumberContentItem", "WFDictionaryContentItem"]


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
        """A banner. title is a plain string or a list of parts."""
        return self.add("is.workflow.actions.notification",
                        {"WFNotificationActionTitle": token(title) if isinstance(title, list) else title,
                         "WFNotificationActionBody": token(body_parts),
                         "WFNotificationActionSound": False})

    def vibrate(self):
        # WFVibrateDeviceAction, no parameters needed (dyld cache, 9 December).
        return self.add("is.workflow.actions.vibrate", {})

    def dictate(self, name=None):
        # Dictate Text. Keys and the "After Pause" value from the macOS 26
        # dyld cache, 9 December. Default output name "Dictated Text".
        return self.add("is.workflow.actions.dictatetext", {"WFDictateTextStopListening": "After Pause"}, name)

    def adjust_date(self, input_attachment, minutes_back, name=None):
        # Adjust Date, Subtract: WFDate, WFAdjustOperation, WFDuration (dyld
        # cache, 9 December). Minutes, the unit the timer already proved.
        return self.add("is.workflow.actions.adjustdate",
                        {"WFDate": token([input_attachment]), "WFAdjustOperation": "Subtract",
                         "WFDuration": {"Value": {"Unit": "min", "Magnitude": minutes_back},
                                        "WFSerializationType": "WFQuantityFieldValue"}}, name)

    def health_steps_today(self, name=None):
        # Find Health Samples: identifier and the generic filter keys are in
        # the macOS 26 dyld cache (9 December); the Mac has no Health, so the
        # sample type value, the "is today" operator (1003) and the output
        # name are from the file format as known and VERIFY on the phone. If
        # the filter row is blank on the phone, set "Start Date is today" by
        # hand once (RUNBOOK 4.3).
        return self.add("is.workflow.actions.filter.health.quantity",
                        {"WFHealthQuantitySampleType": "Steps",
                         "WFContentItemFilter": {
                             "Value": {"WFActionParameterFilterPrefix": 1,
                                       "WFActionParameterFilterTemplates": [
                                           {"Operator": 1003, "Property": "Start Date", "Removable": True,
                                            "Values": {}}],
                                       "WFContentPredicateBoundedDate": False},
                             "WFSerializationType": "WFContentPredicateTableTemplate"},
                         "WFContentItemSortProperty": "Start Date",
                         "WFContentItemSortOrder": "Latest First"}, name)

    def statistics(self, operation="Sum", name=None):
        # Calculate Statistics on the previous action's output (no Input set,
        # so Shortcuts feeds it the item before). Keys from the dyld cache,
        # 9 December. Default output name "Statistics".
        return self.add("is.workflow.actions.statistics", {"WFStatisticsOperation": operation}, name)

    # The server's reply: {"accepted":n, ..., "show": {"title","body","open"} | null}.
    def reply_show(self, reply_uuid):
        """Opens the reply's card, if the server sent one. Returns (group,
        title attachment, body attachment); the caller renders, then end_if."""
        rd = self.to_dict(out(reply_uuid, "Shortcut Result"), "Reply dictionary")
        show = self.dict_value(out(rd, "Dictionary"), "show", "Show")
        g = self.if_has_value(out(show, "Dictionary Value"))  # VERIFY: a null show must read as no value
        title = self.dict_value(out(show, "Dictionary Value"), "title", "Title")
        body = self.dict_value(out(show, "Dictionary Value"), "body", "Body")
        return g, out(title, "Dictionary Value"), out(body, "Dictionary Value")

    def reply_banner(self, reply_uuid, fallback=None):
        """A banner with the server's card when there is one, else the
        fallback (title, body) when given. Banners do not block, so this is
        safe inside an automation."""
        g, title, body = self.reply_show(reply_uuid)
        self.notify([title], [body])
        if fallback:
            self.otherwise(g)
            self.notify(fallback[0], [fallback[1]])
        self.end_if(g)

    def event(self, kind, payload_attachment, name="Event"):
        """The event line with a payload dictionary inlined as JSON."""
        return self.text(['{"kind":"', kind, '","payload":', payload_attachment, "}"], name)

    def optional_line(self, prompt="Say a line?"):
        """A menu, Speak or Skip, then dictation. Leaves the words, or an
        empty text, in the variable Line."""
        self.set_var_text("Line", "")
        g = self.menu(prompt, ["Speak", "Skip"])
        self.menu_item(g, "Speak")
        d = self.dictate("Spoken")
        self.set_var("Line", out(d, "Dictated Text"))
        self.menu_item(g, "Skip")
        self.end_menu(g)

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

    def workflow(self, accepts_input, glyph, colour, input_classes=None):
        if accepts_input:
            classes = input_classes or ["WFDictionaryContentItem", "WFStringContentItem"]
        else:
            classes = []
        return {
            "WFWorkflowClientVersion": "2605.0.5",
            "WFWorkflowMinimumClientVersion": 900,
            "WFWorkflowMinimumClientVersionString": "900",
            "WFWorkflowIcon": {"WFWorkflowIconStartColor": colour, "WFWorkflowIconGlyphNumber": glyph},
            "WFWorkflowImportQuestions": [],
            "WFWorkflowTypes": [],
            "WFWorkflowInputContentItemClasses": classes,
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


DATE = "yyyy-MM-dd"
PURPLE = 4271458815


def dos_wake():
    """Runs from the alarm automation ("Alarm is stopped"). Logs alarm.stopped
    with the alarm's label when the automation hands the alarm over, else "".
    The server's reply (up at 7:31, the night) comes as a banner."""
    b = Builder()
    g = b.if_has_value(shortcut_input())
    d = b.dictionary_action({"label": token([shortcut_input(as_text())])}, "Payload")
    b.set_var("Payload", out(d, "Dictionary"))
    b.otherwise(g)
    d2 = b.dictionary_action({"label": ""}, "Payload")
    b.set_var("Payload", out(d2, "Dictionary"))
    b.end_if(g)
    ev = b.event("alarm.stopped", var("Payload"))
    reply = b.run("DOS Log", out(ev, "Text"), "Reply")
    b.reply_banner(reply)
    return b.workflow(True, 59511, ORANGE, ANY_INPUT)


PAUSE_NEEDS = NEEDS + [("Just open it", "none", None)]


def dos_app_opened(app, label):
    """Runs when Instagram or TikTok opens. Logs the open, shows the minutes
    the server answers with, asks why, logs the answer. It never blocks: every
    choice proceeds. Offline the open is queued and the shortcut stops at the
    failed post, so no menu; that is by design (a failed post stops DOS Log).
    Needs sent: calm, escape, stimulation, bored, reward, none. The server's
    app.pause_choice schema must accept these (noted for the database agents)."""
    b = Builder()
    ev = b.text(['{"kind":"app.opened","payload":{"app":"', app, '"}}'], "Event")
    reply = b.run("DOS Log", out(ev, "Text"), "Reply")
    b.reply_banner(reply)
    g = b.menu("Why?", [title for title, _, _ in PAUSE_NEEDS])
    for title, need, line in PAUSE_NEEDS:
        b.menu_item(g, title)
        b.set_var_text("Need", need)
        if line:
            b.notify("Instead", [line])
    b.end_menu(g)
    ev2 = b.text(['{"kind":"app.pause_choice","payload":{"app":"', app, '","need":"', var("Need"),
                  '","proceeded":true}}'], "Choice")
    b.run("DOS Log", out(ev2, "Text"), "Reply 2")
    return b.workflow(False, 59511, PURPLE)


def dos_app_closed(app):
    """Runs when the app closes. One line, nothing shown."""
    b = Builder()
    ev = b.text(['{"kind":"app.closed","payload":{"app":"', app, '"}}'], "Event")
    b.run("DOS Log", out(ev, "Text"), "Reply")
    return b.workflow(False, 59511, PURPLE)


def dos_tap():
    """Runs from the Wallet Transaction automation with the transaction as
    input. Always logs the transaction's text as raw; adds merchant and card
    when the input offers them as properties (VERIFY the names on the phone).
    The amount is left to the server's parser: a property might render as
    "$12.30", and the schema wants a number."""
    b = Builder()
    g = b.if_has_value(shortcut_input(prop("Merchant")))
    d = b.dictionary_action({"raw": token([shortcut_input(as_text())]),
                             "merchant": token([shortcut_input(prop("Merchant"))]),
                             "card": token([shortcut_input(prop("Card"))])}, "Payload")
    b.set_var("Payload", out(d, "Dictionary"))
    b.otherwise(g)
    d2 = b.dictionary_action({"raw": token([shortcut_input(as_text())])}, "Payload")
    b.set_var("Payload", out(d2, "Dictionary"))
    b.end_if(g)
    ev = b.event("pay.tapped", var("Payload"))
    reply = b.run("DOS Log", out(ev, "Text"), "Reply")
    b.reply_banner(reply)
    return b.workflow(True, 59511, GREEN, ANY_INPUT)


def dos_bank():
    """Runs from a Notifications automation (one per bank app) with the
    notification as input. Logs its text whole; the server parses. The app
    name is "unknown" until the phone shows what the input carries (VERIFY:
    if the notification arrives with an app property, the next pack reads it)."""
    b = Builder()
    d = b.dictionary_action({"raw": token([shortcut_input(as_text())]), "app": "unknown",
                             # body: the registered schema's required key, kept until the
                             # relaxed schema (raw, app) is live, so no alert is refused.
                             "body": token([shortcut_input(as_text())])}, "Payload")
    ev = b.event("bank.notified", out(d, "Dictionary"))
    b.run("DOS Log", out(ev, "Text"), "Reply")
    return b.workflow(True, 59511, GREEN, ANY_INPUT)


def dos_note():
    """Double Back Tap. Listens until a pause, logs the words. Nothing heard,
    nothing logged."""
    b = Builder()
    d = b.dictate("Spoken")
    g = b.if_has_value(out(d, "Dictated Text"))
    p = b.dictionary_action({"text": token([out(d, "Dictated Text")]), "via": "back_tap"}, "Payload")
    ev = b.event("note.captured", out(p, "Dictionary"))
    b.run("DOS Log", out(ev, "Text"), "Reply")
    b.notify("Noted.", [out(d, "Dictated Text")])
    b.otherwise(g)
    b.notify("Nothing heard.", ["Tap the back twice and speak."])
    b.end_if(g)
    return b.workflow(False, 59511, BLUE)


def dos_water():
    """Triple Back Tap, or "Hey Siri, log a bottle". Buzzes at once (offline
    too), logs one bottle, shows the day's count when the server sends it."""
    b = Builder()
    b.vibrate()
    ev = b.text(['{"kind":"water.logged","payload":{"bottles":1}}'], "Event")
    reply = b.run("DOS Log", out(ev, "Text"), "Reply")
    b.reply_banner(reply, ("Bottle logged.", "Counted on Today."))
    return b.workflow(False, 59511, BLUE)


def dos_morning():
    """Energy 1 to 5, an optional spoken line, one checkin.morning. The reply
    is the day mode the server set, as a card (he is holding the phone)."""
    b = Builder()
    g = b.menu("Energy this morning, 1 to 5?", [str(n) for n in range(1, 6)])
    for n in range(1, 6):
        b.menu_item(g, str(n))
        b.set_var_text("Energy", str(n))
    b.end_menu(g)
    b.optional_line("A line about today?")
    d = b.dictionary_action({"energy": Num([var("Energy")]), "text": token([var("Line")])}, "Payload")
    ev = b.event("checkin.morning", out(d, "Dictionary"))
    reply = b.run("DOS Log", out(ev, "Text"), "Reply")
    g2, title, body = b.reply_show(reply)
    b.show_result([title, "\n\n", body])
    b.end_if(g2)
    return b.workflow(False, 59511, ORANGE)


def dos_evening():
    """Two marks, then an optional spoken line. The marks name the day by the
    4am rule (before 4am it is still yesterday), so a late mark lands on the
    right day. The two clean.status lines go straight to the queue and the
    check-in goes through DOS Log, which flushes all three: a failed post
    stops a shortcut, so three DOS Log runs offline would lose two marks."""
    b = Builder()
    g = b.menu("Weed today?", ["Clean", "Slipped"])
    b.menu_item(g, "Clean")
    b.set_var_text("Weed", "true")
    b.menu_item(g, "Slipped")
    b.set_var_text("Weed", "false")
    b.end_menu(g)
    g2 = b.menu("Nicotine today?", ["Clean", "Slipped"])
    b.menu_item(g2, "Clean")
    b.set_var_text("Vape", "true")
    b.menu_item(g2, "Slipped")
    b.set_var_text("Vape", "false")
    b.end_menu(g2)
    when = b.now("Now")
    stamp = b.format_date(out(when, "Date"), STAMP, "Stamp")
    shifted = b.adjust_date(out(when, "Date"), 240, "Day clock")
    day = b.format_date(out(shifted, "Adjusted Date"), DATE, "Day")
    for substance, v in (("weed", "Weed"), ("vape", "Vape")):
        line = b.text(['{"kind":"clean.status","occurred_at":"', out(stamp, "Formatted Date"),
                       '","payload":{"substance":"', substance, '","clean":', var(v),
                       ',"date":"', out(day, "Formatted Date"), '"}}'], "Mark")
        b.append_file(QUEUE, out(line, "Text"))
    b.optional_line("Thirty seconds about today?")
    d = b.dictionary_action({"text": token([var("Line")])}, "Payload")
    ev = b.event("checkin.evening", out(d, "Dictionary"))
    reply = b.run("DOS Log", out(ev, "Text"), "Reply")
    b.reply_banner(reply, ("Marked.", "Both marks and the check-in are in."))
    return b.workflow(False, 59511, ORANGE)


def dos_steps():
    """Today's steps from Health, summed, as one health.steps line. Health is
    readable only while the phone is unlocked (brief 8.4), so this runs by
    hand or from DOS Morning later, never from a locked-phone trigger.
    VERIFY on the phone: the filter, the sum, the number in the JSON."""
    b = Builder()
    b.health_steps_today("Samples")
    stats = b.statistics("Sum", "Steps")
    when = b.now("Now")
    today = b.format_date(out(when, "Date"), DATE, "Today")
    d = b.dictionary_action({"date": token([out(today, "Formatted Date")]),
                             "steps": Num([out(stats, "Statistics")])}, "Payload")
    ev = b.event("health.steps", out(d, "Dictionary"))
    b.run("DOS Log", out(ev, "Text"), "Reply")
    b.notify("Steps logged.", [out(stats, "Statistics"), " today."])
    return b.workflow(False, 59511, GREEN)


PROBE = "DOS Probe 5"


def dos_probe():
    """A Mac test, run with `shortcuts run "DOS Probe 5"`: a dictionary with a
    quoted, two-line text and a number from a variable, inlined into an event
    line; and the 4am day clock. Writes both to DavidOS/probe5.txt in the
    Shortcuts iCloud folder (the CLI's own output arrives empty, 9 December)."""
    b = Builder()
    b.set_var_text("Energy", "3")
    d = b.dictionary_action({"text": 'He said "fine"\nthen stopped', "energy": Num([var("Energy")]), "via": "probe"}, "Payload")
    ev = b.event("probe", out(d, "Dictionary"))
    when = b.now("Now")
    shifted = b.adjust_date(out(when, "Date"), 240, "Day clock")
    day = b.format_date(out(shifted, "Adjusted Date"), DATE, "Day")
    stamp = b.format_date(out(when, "Date"), STAMP, "Stamp")
    res = b.text([out(ev, "Text"), "\nday=", out(day, "Formatted Date"), "\nnow=", out(stamp, "Formatted Date")], "Result")
    b.append_file(f"{FOLDER}/probe5.txt", out(res, "Text"))
    b.show_result(["probe 5 done"])
    return b.workflow(False, 59511, GREY)


# Name, builder, in the order they are added. DOS Config is separate (the key).
PACK = [
    ("DOS Log", dos_log),
    ("DOS Flush", dos_flush),
    ("DOS Ping", dos_ping),
    ("DOS Craving", dos_craving),
    ("DOS Docked", lambda: dos_charger("charger.connected")),
    ("DOS Undocked", lambda: dos_charger("charger.disconnected")),
    ("DOS Wake", dos_wake),
    ("DOS Instagram Opened", lambda: dos_app_opened("instagram", "Instagram")),
    ("DOS Instagram Closed", lambda: dos_app_closed("instagram")),
    ("DOS TikTok Opened", lambda: dos_app_opened("tiktok", "TikTok")),
    ("DOS TikTok Closed", lambda: dos_app_closed("tiktok")),
    ("DOS Tap", dos_tap),
    ("DOS Bank", dos_bank),
    ("DOS Note", dos_note),
    ("DOS Water", dos_water),
    ("DOS Morning", dos_morning),
    ("DOS Evening", dos_evening),
    ("DOS Steps", dos_steps),
]


def write(name, wf):
    BUILD.mkdir(parents=True, exist_ok=True)
    path = BUILD / f"{name}.shortcut"
    with open(path, "wb") as f:
        plistlib.dump(wf, f, fmt=plistlib.FMT_BINARY)
    return path


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("what", choices=["all", "config", "pack", "probe", "names"])
    ap.add_argument("--endpoint")
    ap.add_argument("--device")
    a = ap.parse_args()
    if a.what == "names":
        for name, _ in PACK:
            print(name)
        return
    written = []
    if a.what in ("all", "config"):
        if not a.endpoint or not a.device:
            sys.exit("config needs --endpoint and --device, and the key on stdin")
        device_key = sys.stdin.readline().strip()
        if len(device_key) < 32:
            sys.exit("no device key on stdin")
        written.append(write("DOS Config", dos_config(a.endpoint, a.device, device_key)))
    if a.what in ("all", "pack"):
        for name, build in PACK:
            written.append(write(name, build()))
    if a.what == "probe":
        written.append(write(PROBE, dos_probe()))
    for p in written:
        print(p.name)


if __name__ == "__main__":
    main()
