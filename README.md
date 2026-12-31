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

## What it does

- Groups papers by theme and method, and by type in real folders (research papers, journals, essays, scrap notes, or your own)
- Opens a paper on your main notes, with one tab per section, each with its own notes and questions
- Highlights text, and replaces misread formulas with a picture cropped from the page
- Answers questions about a sentence or a section with Claude
- Exports notes, highlights and questions as Markdown to a folder you choose
- Cozy, light and dark looks, with any accent color you like for light and dark

## Using Claude

Asking questions, sorting papers and repairing text use Claude, through your own API key from [platform.claude.com](https://platform.claude.com/settings/keys). Add it under **Paper cabinet > Claude Settings…**. Anthropic bills you for what you use, separately from a Claude subscription. Everything else works without a key.

## What leaves your Mac

- **Claude**: text and pictures from a paper, only when you use a Claude feature. If you turn on "Auto-sort with Claude", that includes every paper you add. Your key is kept in the Mac's keychain and is sent only to Anthropic.
- **Crossref**: a paper's DOI number, to look up its title, authors and year.
- **cdnjs and Google Fonts**: the app fetches its PDF reader, formula display and fonts from there, so adding a PDF needs the internet.
- **GitHub**: the app checks here for new versions.

There are no accounts and no tracking. Only add papers you have the right to use.

## For developers

| File | What is in it |
| --- | --- |
| `app/` | The screens: `index.html`, `app.js` (library, notes, questions, export), `parse.js` (reads papers), `crop.js` (crops pictures) |
| `mac/main.swift` | The Mac window, folder access, Claude requests and updates |
| `mac/standalone.js` | Connects the screens to the Mac app |
| `mac/build.sh` | Builds the app with Apple's command line tools |
| `.github/workflows/release.yml` | Releases a version whenever the number in `VERSION` changes |

To release a version, change the number in `VERSION` and push to `main`. The commit message becomes the "What's new" text.
