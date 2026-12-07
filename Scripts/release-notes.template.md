# Release notes — write for everyone

These notes go straight to users: the in-app updater (Sparkle appcast) and the
public `/changelog`. Many Olma users are not technical, and many do not speak
English as a first language. Write so anyone understands at a glance.

`Scripts/release.sh ... --notes <file>` reads a file in this shape:

- The **first non-bullet line** is the one-line summary (the headline benefit).
- Every line starting with `- ` is a **bullet**.

## The rules

- Plain, everyday words. No jargon, no internals. Say "on your Mac", not
  "on-device"; "the recording bar", not "the pill"; "writes it down", not
  "post-processes the transcript".
- Short sentences, one idea each. Two short sentences beat one long one.
- Lead with what the user gets, not how it works.
- Use "you" and "your". Active voice, present tense. Imperative for actions
  ("Turn on …").
- Reassure where a change might worry someone ("If you're already speaking
  English, nothing changes.").
- No em dashes or double dashes. British English spelling.
- Only name things the user sees in the app (mode names, menu items, settings).
  Never version numbers, file names, or code terms.

## Good (this is the bar — from 1.3.0)

```
Speak in any language, and Olma writes it in English.
- Turn on "Translate to English" in Settings or the menu bar.
- Then speak in any language, and Olma types it out in clear English.
- It all happens on your Mac. If you're already speaking English, nothing changes.
```

## Too technical — don't (the 1.3.0 draft before the rewrite)

```
New "Translate to English" toggle in Settings and the menu bar.
- When on, your dictation is translated to natural English on-device before it's pasted.
- Runs before any rewrite mode, and skips translating when you're already speaking English.
```
