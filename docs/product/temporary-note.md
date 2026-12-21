---
title: Temporary notes
description: The fourth note type — an ordinary note in a folder that deletes itself at a set time
status: living
updated: 2026-12-21
---

# Temporary notes (一時ノート)

This settles the "vanishing scratch pad" from [roadmap §5 #13](roadmap.md) and replaces that entry's design. Implementation belongs in an issue and its PRs; this file fixes *what* ships.

## 1. What it is

A **fourth note type**, next to Markdown, Scrap, and TODO: an ordinary note, stored on the server and filed in a folder, that **deletes itself at a set time**.

It is for drafts that aren't meant to stay: AI prompts written one after another, or a message to a teacher drafted today, checked tomorrow, then sent. Once it has been sent, nothing needs to be cleaned up, because the note goes away by itself.

- Created from the same new-note buttons in the files pane, in the open folder. There can be as many as needed.
- Written with the same Markdown editor and preview as a Markdown note (list continuation, shortcuts, `lib/markdown_renderer.js`). No new editor or rendering library.
- While it lives, it is an ordinary note: in its folder, autosaved with the same `lock_version` conflict handling, searchable, in the palette, pinnable, movable, exportable, readable on every device. Offline it follows the normal-note rule (readable, not editable).

## 2. Why not browser-only

The earlier design kept the body in the tab's `sessionStorage` and never sent it to the server. It was dropped on 2026-12-21, because it can't serve the use it is for:

- A draft must still be there tomorrow, and maybe on another device. `sessionStorage` is gone when the tab or browser closes, and it is never on a second device.
- Drafts come in batches. A browser-only note has no server row, so it can't sit in a folder or a list, and the design allowed only one per tab.
- A second mode would have meant two sets of rules for one note type. One kind of temporary note is simpler to explain and to build.

So it no longer shrinks the attack surface: a temporary note is in the database and in backups while it lives, like any note. If content must never reach the server, don't write it in Toishi Note.

## 3. The time limit

- **Every temporary note has one.** There is no "keep forever": that is what "Save as Markdown note" (§5) is for.
- **Default: 1 week from the last edit.** Long enough for "write today, check tomorrow, send", and short enough that forgotten drafts clear themselves.
- **Picker:** 1 day / 1 week / 1 month / a custom date and time. A duration counts from the last edit: each content update moves `expires_at`, and reads don't. A custom date and time is fixed and doesn't move. It can be changed at any time.
- **Visible.** The note shows when it will vanish, and its row in the files list has a clock icon with the remaining time.
- **At expiry it is deleted, not archived or trashed.** An hourly Solid Queue job deletes expired temporary notes, images included. Until that job runs, an expired note must already be unreachable: not listed, not openable, not editable, not in the palette or search.
- **Backups.** A backup taken while the note lives contains it, and deleting the note doesn't reach into old backups. The picker says so in one line.

## 4. Seeing all of them: the sidebar section

A **"Temporary notes" section in the sidebar**, built the same way as the pinned section. It lists every live temporary note across all notebooks, soonest to expire first, each with its remaining time and its notebook / folder as a tooltip. It is hidden when there are none.

The notes still live in their folders; this section is only a view. It works as a drafts inbox without a folder-less note, which would need a `user_id` on `notes` and new ownership scoping for every query (today ownership goes `User → notebooks → notes`).

## 5. Getting something out of it

Content leaves a temporary note only by an explicit user action:

- **Copy:** copies the Markdown, for pasting into an AI chat or a message. Available offline too.
- **Send to Scrap:** appends the content as one item to a Scrap note the user picks from a list of their Scrap notes (all notebooks, most recently viewed first, with the open Scrap note preselected if there is one).
- **Save as Markdown note:** turns it into an ordinary Markdown note in the same folder, keeping its title and dropping the time limit. This is how a draft is kept for good.

After Send to Scrap succeeds, the temporary note is deleted, with a toast linking to the Scrap note. On failure nothing is deleted. Copy deletes nothing: the draft stays until its time limit, so it can be checked again after sending.

## 6. Relation to other roadmap items

- **v0.5 archive with expiry** reuses what this ships: the `expires_at` column and the time picker. What happens at expiry depends on the note type: a temporary note is deleted, and a Markdown or Scrap note moves to Archive.
- **Trash (v0.4)** and its `notes.status` column don't apply: an expired temporary note is deleted outright. Deleting one by hand goes to Trash like any note.
- **Offline (v0.4, #126).** The #126 decision named the vanishing pad as the one exception to "no offline writing". With the pad gone, there is no exception: offline is read-only for every note type. The reconnect prompt from the old #13 entry is dropped. Offline detection itself (a banner, saving disabled) stays in v0.4.

## 7. Open for the implementation plan

- The note-type value (`temp` is assumed) and its icon.
- Whether the expiry sweep should run more often than hourly. It is optional, since expired notes are already unreachable before the sweep runs.
