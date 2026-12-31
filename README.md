# Paper cabinet

A Mac app for keeping research papers. It stores papers in an ordinary folder on your Mac, names them `year_author_title`, and keeps your notes, highlights and questions beside them.

## Download

1. Open the **Releases** section of this page and download **Paper-cabinet.zip** from the newest version.
2. Double-click the zip, then drag **Paper cabinet** into your **Applications** folder. Updates only work from there.
3. Open it. The first time, macOS says it cannot check the app, because it is not registered with Apple. Click **Done**, open **System Settings > Privacy & Security**, scroll down, and click **Open Anyway**.

It needs macOS 14.5 or newer, on an Apple or Intel Mac.

## Updates

When a new version is out, the app shows "Version 1.0.1 is available". Click **Update**: it downloads the new version, closes and opens again. Papers and notes live in your own folder, not in the app, so they stay as they are.

You can also choose **Paper cabinet > Check for Updates…**. After an update macOS may ask again whether the app may use your folder or your saved Claude key.

## If you have an older copy

Your papers and notes are in your papers folder (usually **Paper cabinet** on the Desktop), not in the app. Whatever you do below, **do not delete that folder**.

**You start it with `start.command`, on a Mac.** Close it and its black window, then install the Mac app as above. If your papers are in the usual place they appear by themselves; if not, choose your folder when it asks. Once you see your papers, you can delete the old app folder, the one with `start.command` in it. The Mac app does not have the Gemini, OpenAI and "Copy prompt" choices, and it asks for a Claude key again.

**You start it with `start.bat`, on Windows.** There is no Windows version of this app yet. Keep using the one you have.

**You made it with your own Claude account.** Either install the Mac app as above, which uses Ollama or a Claude API key, or keep using your Claude subscription and update your copy: open the Claude desktop app and paste this.

> Update my existing artifact called "Paper cabinet". Do not make a new one, and do not touch my papers folder. Replace its files with index.html, app.js, parse.js and crop.js from the app folder of https://github.com/yuzer13/paper-cabinet, exactly as they are, without rewriting them. Keep its access to my folder and to Claude, and let it send pictures to Claude.

If Claude cannot fetch the files, click **Code > Download ZIP** on this page and attach the four files from its `app` folder.

Do not keep two copies open at the same time.

## What it does

- Groups papers by theme and method, and by type in real folders (research papers, journals, essays, scrap notes, or your own)
- Opens a paper on your main notes, with one tab per section, each with its own notes and questions
- Highlights text, and replaces misread formulas with a picture cropped from the page
- Answers questions about a sentence or a section with Claude, or free with Ollama
- Exports notes, highlights and questions as Markdown to a folder you choose
- Cozy, light and dark looks, with any accent color you like for light and dark

## Choosing an AI

Asking questions, sorting papers and repairing text need an AI. Choose one under **Paper cabinet > AI Settings…**. Everything else works without one.

- **Ollama, free.** Runs on your own Mac, with no account or key. Install it from [ollama.com](https://ollama.com/download), download a model in it, then choose that model in AI Settings. A Mac with 16 GB of memory or more works best. Answers are usually weaker and slower than Claude's. Reading pictures needs a model with vision.
- **Claude, paid.** Uses your own API key from [platform.claude.com](https://platform.claude.com/settings/keys). Anthropic bills you for what you use, separately from a Claude subscription.

## What leaves your Mac

- **Claude**, if you chose it: text and pictures from a paper, only when you use an AI feature. If you turn on "Auto-sort with Claude", that includes every paper you add. Your key is kept in the Mac's keychain and is sent only to Anthropic.
- **Ollama**, if you chose it: nothing, unless you pick a model marked "(online)". Those run on Ollama's servers, so the text and pictures go there.
- **Crossref**: a paper's DOI number, to look up its title, authors and year.
- **cdnjs and Google Fonts**: the app fetches its PDF reader, formula display and fonts from there, so adding a PDF needs the internet.
- **GitHub**: the app checks here for new versions.

There are no accounts and no tracking. Only add papers you have the right to use.

## For developers

| File | What is in it |
| --- | --- |
| `app/` | The screens: `index.html`, `app.js` (library, notes, questions, export), `parse.js` (reads papers), `crop.js` (crops pictures) |
| `mac/main.swift` | The Mac window, folder access, Claude and Ollama requests, and updates |
| `mac/standalone.js` | Connects the screens to the Mac app |
| `mac/build.sh` | Builds the app with Apple's command line tools |
| `.github/workflows/release.yml` | Releases a version whenever the number in `VERSION` changes |

To release a version, change the number in `VERSION` and push to `main`. The commit message becomes the "What's new" text.
