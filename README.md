# Cutroom

A Mac app for short vertical videos. You film yourself talking, Claude makes the first cut, you move things around, Claude adds pictures, b-roll, captions and music in your own style, and posts it when you say so.

Your footage stays on your Mac. What you say is turned into text on your Mac too; Claude sees that text and still frames.

## You need

- A Mac with macOS 15 or later, and about 5 GB free
- A paid Claude plan (Cutroom runs Claude Code with your account)
- To post from the app: a free [Buffer](https://buffer.com) account and a free [Vercel](https://vercel.com) account. Without them, finished videos wait in `04_review`

## Install

In Terminal, in the folder where you want your videos to live:

```
git clone https://github.com/voltage-egatlov/cutroom.git
cd cutroom
./install.sh
```

It builds the app and opens it. The setup in the app installs the rest, connects Claude, and helps you design your style: Claude suggests three looks from what you tell it, you change the closest one, then try it on a clip of your own.

This folder is your project: clips, edits and finished videos all live in it. Git ignores them, so they're never uploaded with the code.

## Your style

Two files in `style/`, both made by the setup:

- `style.json`: what gets drawn (font, size, colour, picture frames, music volume)
- `rules.md`: what a video of yours should be, in plain words. Claude reads it before every cut

Change them with File › Set Up Cutroom, or by hand.

## Update

```
git pull
./install.sh
```

## Making the downloadable app

`Cutroom/release.sh` builds `Cutroom/dist/Cutroom-<version>.dmg`: the app with its own ffmpeg, whisper.cpp and Python inside, so it needs no Terminal, Homebrew or developer tools. Apple silicon, macOS 15 or later. The first run compiles the tools from source (about 10 minutes, into `Cutroom/.tools`). To run on other Macs it has to be signed with a Developer ID and checked by Apple: see the top of the script.

## Folders

| Folder | What's in it |
|---|---|
| `00_ideas` | a list of what to film and how far each one is |
| `01_raw` | your clips, never changed |
| `02_work` | the edit of each video |
| `04_review` | rendered drafts |
| `05_exports` | what was posted |
| `06_assets` | music, fonts, the speech model |
| `07_scripts` | the scripts that listen, cut and render |
| `08_published` | a log of your posts |

## Licence

MIT, see `LICENSE`. The tools it installs (ffmpeg, whisper.cpp, Claude Code) have their own.
