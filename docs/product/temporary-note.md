---
title: Temporary notes
description: The fourth note type — a note that vanishes, either kept only in this browser tab or kept on the server until a set time
status: living
updated: 2026-12-21
---

# Temporary notes (一時ノート)

This settles the "vanishing scratch pad" from [roadmap §5 #13](roadmap.md) and replaces that entry's design. Implementation belongs in an issue and its PRs; this file fixes *what* ships.

## 1. What it is

A **fourth note type**, next to Markdown, Scrap, and TODO: a note that **vanishes**. It is for drafts that aren't meant to stay: AI prompts written one after another, or a message to a teacher drafted today, checked tomorrow, then sent.

Each temporary note has one of two modes, and both behave the same way wherever they can:

| Mode | Label | Where the body lives | When it vanishes |
|---|---|---|---|
| **Don't keep** | 残さない | This browser tab's `sessionStorage` only. Never sent to the server. | When the tab's session storage goes (§3). |
| **Keep until…** (default) | 時間で残す | The server, like any other note. | At its time limit, deleted for good (§4). |

The rule: **with no time limit, nothing reaches the server; with a time limit, the note is stored on the server and the time limit deletes it.**

## 2. What both modes share

- **Created from the files pane,** with a new-note button that opens a modal for the mode and time limit (§7), in the open folder. **There can be as many as needed in either mode.** No one-per-tab limit.
- **Filed in a folder.** Both appear in their folder's file list, with an icon that shows the mode (a tab icon for "don't keep", a clock with the remaining time for "keep until…"). Both can be renamed, moved, and deleted.
- **Same editor.** Written with the same Markdown editor and preview as a Markdown note (list continuation, shortcuts, `lib/markdown_renderer.js`). No new editor or rendering library.
- **Same sidebar section.** A "Temporary notes" section in the sidebar, built like the pinned section, lists every live temporary note of both modes across all notebooks, with its folder as a tooltip. It works as a drafts inbox. Notes with a time limit come first, soonest to expire first, then this tab's browser-only notes, newest first. The section is hidden when there are none.
- **Same way out** (§5).
- **The mode can be switched either way** (§6).

## 3. Don't keep (browser-only)

- **Nothing on the server.** No `notes` row, no title, no body, no request carrying any of it. So it is never in the database, a backup, an export, search, or the palette.
- **How it still sits in a folder.** The browser stores each note as `{ id, folder_id, title, content, updated_at }` in `sessionStorage`. The page's JS adds these notes as rows to the matching folder's file list and to the sidebar section, and opens them in an editor shell that the server renders empty (`?local_note=<id>`). The id is a random value generated in the browser. The server sees that id in the URL, and never the title or the content. If the folder is deleted or the note can't be placed, it still shows in the sidebar section, and moving it to another folder places it again.
- **Storage key per user.** Stored under a key that includes the user id, and cleared on sign-out. A second account signing in to the same tab must never see the first account's notes. Trusted-header login has no in-app sign-out, which is why the user id in the key matters, not only the sign-out clear.
- **Only in this tab.** Another tab, another browser, or another device doesn't see it. Not a fit for "check it tomorrow": use a time limit for that.
- **Honest copy in the UI.** "Gone when the tab closes" is not quite true, and the label must not promise it:
  - it survives a reload and in-app navigation;
  - duplicating the tab copies it;
  - the browser's "reopen closed tab" and session restore after a restart can bring it back.

  It is a *durability* promise, not a *security* one: browser memory and extensions can still read it. The UI says "Kept only in this tab. Not saved to the server." with that caveat, never "secure" or "private".
- **Size.** If `sessionStorage` refuses a write (quota), show a warning toast and keep the text in the editor. Never drop it silently.
- **Works offline once open.** A note that is already open keeps working without a network: editing and Copy. Only the actions that send something are disabled. Creating or opening one still loads the empty editor page from the server, so that needs a connection until the v0.4 offline work caches the page.

## 4. Keep until… (server, timed)

- **An ordinary note while it lives:** in its folder, autosaved with the same `lock_version` conflict handling, searchable, in the palette, pinnable, exportable, and readable on every device. Offline it follows the normal-note rule: readable, not editable.
- **Default: 1 week from the last edit.** A new temporary note starts in this mode.
- **Picker:** 1 day / 1 week / 1 month / a custom date and time.
  - A duration counts from the last edit: each content update moves `expires_at`, and reads don't.
  - A custom date and time is fixed and doesn't move.
  - It can be changed at any time.
- **At expiry it disappears, and it is deleted later.** It is neither archived nor trashed.
  - **Hidden at once.** `expires_at` itself is the flag. Every read path filters out temporary notes whose `expires_at` is in the past: the file list, the sidebar section, the palette, search, opening, editing, and export. So a note disappears the moment its time passes, without waiting for any job. The check is one comparison against an indexed column, which costs nothing measurable. What matters is that **no** path skips it, so it belongs in the scope every note query already goes through, and gets one test per path.
  - **Deleted weekly.** A weekly Solid Queue job (`recurring.yml`) physically deletes expired temporary notes, images included. Deleting them more often would buy nothing the filter doesn't already give, so the delete can be infrequent and lightweight.
  - **Updates to an expired note are refused as well,** so an autosave from a tab left open can't bring one back. The client shows that the note has expired.
- **Backups.** The body stays in the database until the weekly delete, up to 7 days after expiry, so a backup taken before then contains it. Deleting the note doesn't reach into old backups. The picker says so in one line.

## 5. Getting something out of it

Content leaves a temporary note only by an explicit user action. Neither mode sends anything on its own.

- **Copy:** copies the Markdown, for pasting into an AI chat or a message. Available offline. Deletes nothing.
- **Send to Scrap:** appends the content as one item to a Scrap note the user picks from a list of their Scrap notes (all notebooks, most recently viewed first, with the open Scrap note preselected if there is one). On success the temporary note is removed, with a toast linking to the Scrap note. Disabled offline.
- **Save as Markdown note:** turns it into an ordinary Markdown note in the same folder, keeping the title. For a browser-only note, this is the moment its content first reaches the server. Disabled offline.

On failure nothing is removed.

## 6. Switching modes

- **Don't keep → keep until…:** choosing a time sends the note's title and content to the server, creates a server note in the same folder, and then removes the browser copy. Apart from §5, this is the only way a browser-only note's content reaches the server.
- **Keep until… → don't keep:** after a confirm, the content moves into a new browser-only note in this tab, and the server note is deleted.
  Images can't be kept in the tab, so they are deleted with the server note; when the note has any, the confirm says so, and that their links in the note will no longer display.

## 7. Default mode at creation

**Keep until… 1 week from the last edit** (decided 2026-12-21). The main use is a draft that is checked the next day, and with this default a forgotten choice can't lose it. "Don't keep" is one click away, for content that shouldn't reach the server. That choice has to be made **before** anything is typed, because a server note exists from the moment it is created. So clicking the new-temporary-note button opens a small **modal** first:

- **Mode:** "Keep until…" (selected) or "Don't keep (this tab only)".
- **Time limit**, shown while "Keep until…" is selected: 1 day / **1 week** (selected) / 1 month / custom date and time, with the one-line backup note from §4.
- **Create** (Enter): with nothing changed, Enter creates a 1-week note, so the default costs one extra keystroke. **Cancel** (Esc) creates nothing.

Only after Create is the server note made (or the browser-only note stored). The same modal, without the Create step, changes the mode or time of an existing note (§6).

## 8. Relation to other roadmap items

- **v0.5 archive with expiry** reuses the `expires_at` column and the time picker that this ships. What happens at expiry depends on the note type: a temporary note is deleted, and a Markdown or Scrap note moves to Archive.
- **Trash (v0.4)** and its `notes.status` column don't apply to expiry: an expired temporary note is deleted outright. A server temporary note deleted by hand goes to Trash like any note.
- **Offline (v0.4, #126).** Browser-only temporary notes are still the one exception to "no offline writing", as #126 decided, because they are never synced. The reconnect prompt from the old #13 entry ("send it to the server?") is **dropped**: a browser-only note never offers to upload itself. Offline detection itself (a banner, saving disabled for server notes) stays in v0.4.

## 9. Open for the implementation plan

- The note-type value (`temp` is assumed) and the two icons.
- How the browser-only rows are injected into the server-rendered file list without fighting Turbo's page renders: a Stimulus controller that re-adds them on connect is the likely shape.
- The ordering rule for mixing browser-only rows with server rows in a folder's file list.
