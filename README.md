# Cutroom

**You film yourself talking. Claude makes the first cut. You decide the rest.**

Cutroom is a Mac app for making short vertical videos for TikTok and Instagram. It takes one or two long, messy takes and turns them into a finished video in your own style: cut, captioned, with b-roll, pictures and quiet music. You can change everything by hand, and nothing is posted until you've approved the caption and the time.

**[Download for Mac](https://github.com/voltage-egatlov/cutroom/releases/latest)** · macOS 15 or later · Apple silicon

![Designing a caption style in Cutroom's setup](Cutroom/docs/style.png)

## How a video gets made

1. **Import.** Drop in your clips. Cutroom writes down what you said, and Claude makes a first cut: the best take of each line, in an order that tells a story.
2. **Cut.** Trim, split and reorder on a timeline. Fix a caption's words or timing, or mark a section and have it listened to again. Ask for a picture or b-roll at any moment. Whatever you take out goes on a shelf, so you can put it back.
3. **Polish.** Claude fills in what you asked for, adds what's missing and renders the video. It keeps your cut.
4. **Review.** Watch the result next to a list of what was done and anything that looks off, like a clipped word or a repeated phrase.
5. **Schedule, if you want.** Claude suggests captions from lines you actually said, and a time. You approve both, and it goes out through Buffer.

## Your style, not a template

The first time you open it, Cutroom asks what you make and how it should feel. Claude suggests three looks. You change the closest one, by hand or by saying "calmer" or "bigger words", then try it on a real clip.

Your style is saved as two files you can read and edit: one for how it looks, one with your rules in plain words, like "few, smooth cuts" or "never cover my hands". Claude follows them on every video.

## What you need

- A Mac with Apple silicon, macOS 15 or later, and about 5 GB free
- Claude Code, which setup installs for you. Sign in to it with your own paid Claude plan, or give Cutroom your own Anthropic API key and pay per use
- To be 18 or older, which Claude requires
- Videos in English, for now
- To post from the app: a free [Buffer](https://buffer.com) account and a free [Vercel](https://vercel.com) account. Without them, finished videos wait in a folder

## Install

1. [Download the latest version](https://github.com/voltage-egatlov/cutroom/releases/latest), open it and drag Cutroom to Applications.
2. Open Cutroom and choose where your videos should live.
3. Follow the setup. It downloads the speech model (488 MB) and connects Claude.

## Where your footage goes

Editing and turning speech into text happen on your Mac, and your original clips are never changed. Claude gets the text of what you said and still frames from your clips, not the videos themselves. If you schedule a post, the finished video is uploaded to your own Vercel storage so Buffer can fetch it.

## Pictures from the web

Claude looks for pictures of things you mention, and prefers free ones and official press images. It notes where each one came from in the video's `img/SOURCES.md`. You're responsible for having the right to use what you post.

## Good to know

This is an early version, made by one person for their own videos first. If something breaks, please [open an issue](https://github.com/voltage-egatlov/cutroom/issues).

Cutroom is not made by or affiliated with Anthropic, Buffer or Vercel.

---

## For developers

**Run it from the code.** This needs Apple's command line tools and Homebrew; the script offers to install both. The folder you clone becomes your project folder, and git ignores your videos.

```
git clone https://github.com/voltage-egatlov/cutroom.git
cd cutroom
./install.sh
```

To update, run `git pull` and `./install.sh` again.

**Make the download.** `Cutroom/release.sh` builds `Cutroom/dist/Cutroom-<version>.dmg` with its own ffmpeg, whisper.cpp and Python inside. The first run compiles them from source, about 10 minutes. The top of the script explains signing.

| Folder | What's in it |
|---|---|
| `Cutroom` | the app (SwiftUI) |
| `07_scripts` | the scripts that listen, cut and render (Python and ffmpeg) |
| `.claude/skills/make-video` | what Claude is told about making a video |
| `templates` | the starting style and empty lists for a new project |
| `00_ideas` to `08_published` | a project's own files: ideas, clips, edits, drafts, exports, music, post log |

## Licence

MIT, see [`LICENSE`](LICENSE). The download also contains ffmpeg (GPL), whisper.cpp and Python. Their licences and the exact sources are inside the app, in `Contents/Resources/tools/licenses`.
