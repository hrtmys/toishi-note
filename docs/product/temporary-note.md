---
title: Temporary notes
description: The fourth note type — a note that vanishes, either kept only in the browser or kept on the server until a set time
status: living
updated: 2026-12-21
---

# Temporary notes (一時ノート)

This settles the "vanishing scratch pad" from [roadmap §5 #13](roadmap.md). It replaces that entry's design where the two disagree. Implementation belongs in an issue and its PRs; this file fixes *what* ships.

## 1. What it is

A **fourth note type**, next to Markdown, Scrap, and TODO. It is created from the same new-note buttons in the files pane, and it is written with the same Markdown editor and preview as a Markdown note (list continuation, shortcuts, `lib/markdown_renderer.js`). No new editor or rendering library.

What makes it different is that it **vanishes**. When it vanishes depends on one choice, made per note:

| Mode | Label | Where the body lives | When it vanishes |
|---|---|---|---|
| **Don't keep** (default) | 残さない | This browser tab's `sessionStorage` only. Never sent to the server. | When the tab's session storage goes (see §3). |
| **Keep until…** | 時間で残す | The server, like any other note. | At its expiry time, deleted for good. |

The rule that ties the two together: **without a time limit, nothing reaches the server; with a time limit, the note is stored on the server and the time limit deletes it.**

## 2. Why two modes

The original pad was browser-only so it could add a feature while *shrinking* the attack surface (design principle 2). That is still the default. But a browser-only note can't be opened on a phone or survive closing the tab, and "keep this for a day, then get rid of it" is a real want. Rather than give the browser-only mode an expiry it can't enforce across devices, the timed mode is an ordinary server note with an expiry. It shares the expiry mechanism with v0.5's archive (§6), which keeps that one design instead of two.

## 3. Don't keep (browser-only)

- **Nothing on the server.** No `notes` row, no title, no body, no request carrying the content. The server only renders an empty editor shell, which JS fills from `sessionStorage`. So it is never in the database, a backup, an export, search, or the palette.
- **One per tab.** Each tab holds at most one browser-only temporary note. Opening the new-temporary-note button in a tab that already has one opens that one. A tab with unsent content shows a small marker on the button so it isn't forgotten.
- **Not in a folder.** It belongs to no notebook or folder, because the server doesn't know it exists. The folder that was open when it was created doesn't matter.
- **Storage key per user.** Stored under a key that includes the user id, and cleared on sign-out. A second account signing in to the same tab must never see the first account's note. (Trusted-header login has no in-app sign-out, which is why the user id in the key matters, not only the sign-out clear.)
- **Honest copy in the UI.** "Gone when the tab closes" is not quite true, and the label must not promise it:
  - it survives a reload and in-app navigation;
  - duplicating the tab copies it;
  - the browser's "reopen closed tab" and session restore after a restart can bring it back.
  
  And it is a *durability* promise, not a *security* one: browser memory and extensions can still read it. The UI text says "Kept only in this tab. Not saved to the server." plus that caveat, not "secure" or "private".
- **Size.** If `sessionStorage` refuses a write (quota), show a warning toast and keep the text in the editor; never drop it silently.
- **Works offline.** It needs no network by construction, so it keeps working while the app is offline. Only the actions that send something (§5) are disabled.

## 4. Keep until… (server, timed)

- **Turning it on is an explicit action.** Choosing a time on a browser-only note creates a server note of type `temp` in the folder currently open (a folder is required, as for any note) with the current content, then clears the browser copy. This is the only way a browser-only note's content reaches the server, apart from §5.
- **Choosing the time.** The same picker as the v0.5 archive: 1 hour / 1 day / 1 month / a custom date and time. A preset counts from the last edit (each content update moves `expires_at`; reads don't). A custom date and time is fixed and doesn't move.
- **Visible deadline.** The note shows when it will vanish, and its row in the files list shows a clock icon. It can be changed at any time.
- **At expiry it is deleted, not archived.** That is the difference from the v0.5 archive, where an expired note moves to the Archive section. A temporary note doesn't go to Trash either (it was meant to vanish).
- **Expired means gone right away,** not at the next sweep. An hourly Solid Queue job deletes expired temporary notes, and until it runs, an expired note must already be unreachable: not listed, not openable, not editable, not in the palette or search.
- **Otherwise an ordinary note while it lives:** in its folder, searchable, in the palette, pinnable, movable, exportable, autosaved with the same `lock_version` conflict handling. Offline it follows the normal-note rule: readable, not editable.
- **Stopping the timer returns it to "don't keep".** After a confirm, the server note is deleted and its content moves into this tab's browser-only note (if that tab already holds one, the confirm says it will be replaced). There is no "keep forever" — that is what "Save as Markdown note" (§5) is for.
- **Backups.** A backup taken while the note lives contains it, and deleting the note doesn't reach into old backups. The time-limit picker says so in one line.

## 5. Getting something out of it

Content leaves a temporary note only by an explicit user action. There is no auto-send in either mode.

- **Copy** — copies the Markdown. Always available, offline included.
- **Send to Scrap** — appends the content as one item to a Scrap note the user picks from a list of their Scrap notes (all notebooks, most recently viewed first, the open Scrap note preselected if there is one). Disabled while offline.
- **Save as Markdown note** — creates an ordinary Markdown note in the open folder, the same as a Scrap item's promote. Disabled while offline.

After a successful Send or Save (a 2xx response), the temporary note is cleared (browser-only) or deleted (timed), with a toast linking to where the content went. On failure nothing is cleared.

## 6. Relation to other roadmap items

- **v0.5 archive with expiry** reuses what this ships: the `expires_at` column and the time picker. What happens at expiry is decided by note type (temporary → delete; Markdown/Scrap → move to Archive).
- **Trash (v0.4)** and its `notes.status` column don't apply to temporary notes: an expired one is deleted outright, not trashed.
- **Offline (v0.4, #126).** The reconnect prompt from the old #13 entry ("content saved offline at HH:MM — send it to the server?") is **dropped**. Browser-only temporary notes simply keep working offline and never offer to upload themselves. Offline detection itself (banner, saving disabled for server notes) stays in v0.4.
- **Non-goals unchanged.** Offline *editing* of server notes is still out (§9); the browser-only mode is not an exception to that rule, because it is never synced.

## 7. Open for the implementation plan

- The note-type value (`temp` is assumed above) and its icon.
- How the browser-only note is routed and rendered in the main pane (a mode param like `todos`, so no content is in the URL).
- Whether the time picker shows a backup warning only for the first timed note or every time.
