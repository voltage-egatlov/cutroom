---
name: make-video
description: Turn whatever raw footage is in an 01_raw/<episode> folder into a finished short, cut it, build the story, add b-roll, object sounds and relevant internet pictures, caption, add music, and (on approval) post via Buffer. Use when the user drops new clips, says "make a video", "edit this", or names an episode folder.
---

# make-video

The user wants to do as little as possible: they film one or two long talking takes plus a few close-ups, drop them in `01_raw/YYYY-MM-DD_slug/`, and you do the rest end to end.

## The user's style comes first
Read `style/rules.md` and `style/style.json` before anything else (if they don't exist, `templates/style/`). `rules.md` is the user's taste in their own words, for story, cuts, picture, sound and posting; `style.json` is what the renderer draws. **Where rules.md and this file disagree, rules.md wins.** Never change either file unless the user asks; when they correct something that should hold for every video, offer to add it to `rules.md`.

- **Look-aways:** the transcript marks `⚠ LOOKS AWAY`; check the frames (holding something up to the lens is a demo, not a look-away). `render.py` prints `WARNING look-away visible` if one slips through: fix the edit list until there are none.
- **Process:** check every render yourself (frames + transcript) and critique it before showing the user; open the result for them. Never post without their explicit go-ahead.

Run everything from the project root. Pipeline code: `07_scripts/pipeline/`. Never modify `01_raw`.

## 1. Analyze
`python3 07_scripts/pipeline/analyze.py 01_raw/<episode>` (≈20–60 s; run in background for long footage)

Then read `02_work/<episode>/transcript.md` and look at every `thumbs/*.jpg` contact sheet. Update the object's row in `00_ideas/item-backlog.md` as it moves idea → notes → filmed → edited → scheduled → posted. Clips are tagged `talk` or `broll`.

## 2. Write the story → one edit list per video, `02_work/<episode>/<name>.json`
Format is documented at the top of `07_scripts/pipeline/render.py` (`speech` pieces + `overlays`). Name it `edit.json` (one shoot = one video; a second version of the same object gets its own `01_raw` folder). Rules:
- **Opening and story:** follow `rules.md`. Re-order freely across clips. `title` is optional on-screen text naming the subject; leave it out when the opening line already names it.
- **Clean cuts:** drop false starts, "so I guess", "anyways", repeats. Whisper word times drift by up to a second, so find exact cut points by test: cut the audio at 2–4 candidate times and transcribe each (`ffmpeg -ss X -t D -i clip -ac 1 -ar 16000 c.wav; whisper-cli -m 06_assets/models/ggml-small.en.bin -f c.wav -np -nt`), keep the earliest clean one. `words.py` gives a first guess.
- **Hide cuts under cutaways:** overlays sit on top of the talking track; put each one across the cut(s) between pieces (`from`/`to` + `start`/`end`). Merge pieces whose gap is just a pause into one piece rather than cutting it. Talking pieces get slow push-ins automatically, no jump zooms.
- **Ending:** follow `rules.md`. A held shot at the end is a `"silent": true` piece.
- `cover`: seconds on the output timeline of the grid-cover frame (see step 5).
- `title` (the object's plain name, optional), `fix` (whisper misspellings, e.g. "Tax East" → "PAX East"), optional `accent` hex (only when `style.json` has `"color": "object"`; otherwise picked by `accent.py`). If a short piece is still mis-captioned, give that speech piece a `"caption"`.
- **Sound:** if a close-up has a real sound worth hearing (a click, a page turn) and `rules.md` wants it, give that overlay `"sound"` (0.5 under the voice, 0.7 on a silent end). Music is automatic (a track from `06_assets/music`, level-matched, ducked under the voice, fading out before the end hold; default volumes come from `style.json`; `"music": false` to drop). If the style has a whoosh, it plays only when a photo card comes in (an overlay can opt in with `"whoosh": true`).
- Captions and title are placed automatically clear of the subject (face/body/object detection): don't hand-position text.

## 3. Pictures from the internet
For each thing worth showing (event, place, product, game, person-who-is-public): search the web, prefer Wikimedia Commons, official press/media kits, or the brand's own site. Download with `curl -sSfL -o 02_work/<episode>/img/<name>.jpg <direct image url>`, then **open the file to check it is the right picture** and not a logo-on-white thumbnail or a watermark. Use `"style": "card"` (framed over blurred talking shot) by default, `"full"` for big scenic photos. Note each picture's source URL in `02_work/<episode>/img/SOURCES.md`.

## 4. Render and check
`python3 07_scripts/pipeline/render.py 02_work/<episode>/<name>.json` → `04_review/<episode>_<name>.mp4`
Output is **HDR by default** when the talking footage is HDR (iPhone HLG, or DJI in HLG mode): 10-bit HLG HEVC, photos and text set to HDR reference white. SDR footage (e.g. Pocket 3 in normal colour) gives a normal SDR file; `--sdr` forces SDR. When footage isn't HDR, tell the user once that filming in HLG would get them HDR.

The renderer fixes or flags the common mistakes itself: it closes gaps under 0.6 s between cutaways (no face flashes), holds a cutaway until the next has faded in, warns `WARNING cut mid-voice` when a join isn't in a pause (move both ends into pauses; never splice mid-sentence; prefer one continuous take with a natural restart), warns `WARNING look-away visible`, and takes caption wording/capitals from a normal whisper pass (timing from the word-level pass). Use `"fade_out": 1.2` on a piece that ends on music/playback. Fix every warning before showing the user.

Check before showing the user: sound too, not just words and frames: measure the level either side of every cut and scan for sudden jumps; read the caption text against what was said (capitals, names, dropped words); look at frames at 2 per second around every cutaway hand-off.
 pull 8 frames (`ffmpeg -i out.mp4 -vf fps=8/<dur>,scale=270:-2,tile=8x1 sheet.jpg`) and look at them (captions readable and inside the frame, no black frames, pictures look right), and transcribe the final audio once to confirm no clipped words. Fix the EDL and re-render rather than hand-patching.

**Automatic QA (`qa.py`, runs at the end of every render; or `python3 07_scripts/pipeline/qa.py <edit list>`).** One check for every mistake the user has caught: words cut at an edge, sentences that end or start mid-way (it listens 3 s past each cut), short fragments, dead air before/after the words, isolated sounds at cuts, repeated words, caption words with no voice near them or never heard in a second listen (invented words), background noise, instrument false starts / cut-off endings, empty-looking b-roll frames and, if the style asks for it, faces in b-roll and b-roll over the opener. Rules:
- Show the user nothing while a `WARN` line is left. Fix it in the edit list and re-render, or, if the cut is deliberate, sign it off on that piece: `"ok": ["ends"], "ok_why": "…"` (tags: edge, ends, starts, fragment, lead, trail, noise, false_start, cut_off). A phrase said twice anywhere in the video (e.g. "my friend Josh" in two lines) is flagged too; keep one, or list a deliberate callback in `"ok_repeats": [...]` with `"ok_repeats_why"`. Signed-off lines still print as `ok …` with the reason.
- Read the printed **story** top to bottom: each line must follow from the last (no topic jumps, no dropped bridge line). It's the one check no script can do.
- Open `render_<name>/qa_broll.jpg` and look at every b-roll frame: does it show what is being said, and does it follow `rules.md`?
- When the user catches something new: if the project has a `.cutroom.json` (its scripts come from the Cutroom app and are replaced when it updates), leave the scripts alone and offer a rule in `rules.md`. Otherwise add a check to `qa.py` and a case to `test_qa.py` (`python3 07_scripts/pipeline/test_qa.py` must pass).

## Cutroom app modes
The Cutroom app runs this skill headless (`claude -p`). The prompt starts with the mode name. Do only that mode, then stop. Never render in these modes: the app runs `render.py --progress` itself.
- **`draft speech only`** (the first cut): do steps 1–2 for the story only. Write `02_work/<ep>/edit.json` with `speech` (+ `fix`, + piece `caption`s if needed) and `"overlays": []`. No pictures, no render. Every story rule from step 2 still applies.
- **`polish`**: the `speech` array is the user's own timing from the app. Keep its order and every in/out exactly; the only change allowed is a small trim to fix a word cut at an edge. Add overlays (b-roll across the cuts), pictures + `img/SOURCES.md`, `fix`/captions, accent, cover, music and the object's sound. If `02_work/<ep>/notes.md` exists, read it: those are the user's notes, latest at the bottom. Apply them.
  - Overlays with `"mine": true` were placed by the user in the app: keep their `from`/`to`/`start`/`end`, `broll`, `offset` and `image`, and never drop one. Add your own cutaways around them, not over them.
  - `captions` in `edit.json` holds the caption words the user changed by hand in the app (text, timing, hidden, added). Never edit, add or remove entries, there or in `heard_again` (sections the user had transcribed again). Fix other misheard words with `fix` as usual. `captions.json` is made by the scripts: don't touch it.
  - **Proofread the captions.** Run `python3 07_scripts/pipeline/captions.py 02_work/<ep>/edit.json --text` and read every line: it's exactly what will be burned in, and the speech program mishears names and rare words ("the basement" for "the Bassman", "Wacom watches" for "making watches"). For each mistake add a `fix`: the exact words as printed → the right ones, with a neighbouring word when one word alone could be right elsewhere. Fix misheard names, brands, model numbers, places, words that make no sense in the story, and capitals of names; look a name up if you aren't sure of its spelling. Leave grammar, filler and wording alone. Run it again to check that every fix took.
  - An overlay with `"want"` but no `broll`/`image` is a request to fill in at that exact spot. `"want": "picture"`: find a picture of what `"note"` says (step 3) and set `image`. `"want": "broll"`: choose the clip and `offset` that fit `"note"` and the words there. No note = your choice. Then remove `want`; keep `mine` and `note`. If nothing suitable exists, leave the request as it is (the renderer skips it) and say so.
  - Finish by writing `02_work/<ep>/polish.json`, the checklist shown to the user: `[{"text": "Added a picture of the Micro Center store", "done": true}, …]`. One short plain line per request in the lanes and per new instruction, then the other things you added or changed. `"done": false` for anything you couldn't do, with the reason in `text`. (The app puts the green Claude check on overlays itself; don't write `by`.)
- **`fix qa`**: read `render_edit/qa.txt` and fix every `WARN` in `edit.json`, or sign it off with `ok`/`ok_why` when the cut is deliberate (step 4 rules).
- **`plan post`**: propose, don't post. No upload, no Buffer changes. Read `08_published/log.csv`, `00_ideas/item-backlog.md` and Buffer's scheduled and sent posts, then write `02_work/<ep>/post.json`:
  `{"captions": ["…", "…", "…"], "when": "2026-12-28T19:30:00-05:00", "why": "one plain sentence", "upcoming": [{"what": "Vega 2 camera", "when": "…"}]}`
  - `captions`: 3 short options built from lines the user actually says in the video, in the style `rules.md` asks for and of the captions already in the log. Nothing that sounds AI-written.
  - `when`: the next free slot in the usual rhythm (see the log), in the time zone and rhythm `rules.md` gives, else the user's own time zone (outfits, if tracked, are in the backlog).
  - `upcoming`: the posts just before and after that slot.
  - If the Buffer tools aren't available, the queue is full, or this episode is already scheduled or posted, write only `{"error": "one plain sentence saying what's wrong and what to do"}`.
- **`schedule post`**: the user approved in the app; this counts as the go-ahead for step 5. Do step 5 for this episode with `approved.caption` word for word and `approved.when` as the exact time (not `addToQueue`), on each channel `rules.md` names, else on TikTok and Instagram, whichever are connected in Buffer. First look in Buffer and in `posts` in `post.json`: never create a post that already exists. Write each Buffer id into `post.json` right after creating it (`"posts": {"tiktok": "<id>", "instagram": "<id>"}`), keeping the other keys. Then add the `log.csv` rows and set the backlog row to `scheduled`. Keep the blob until the posts are sent. If something fails, put one plain sentence in `"error"`.

## 5. Post (only after the user approves the cut)
Posting is public and can't be undone: show the user the review file path and a one-line summary, and post only when they say so (a standing "just post it" from the user counts).
1. Copy the approved file to `05_exports/<episode>_master.mp4` (HDR HEVC if the footage was HDR). Whether HDR survives Buffer/API posting is unverified; if the posted reel looks washed out compared with the file, tell the user and offer posting the HDR file from their phone instead.
2. `URL=$(07_scripts/upload.sh 05_exports/<episode>_master.mp4)`
3. Buffer (`create_post`, mode `addToQueue` unless told otherwise, schedulingType `automatic`): TikTok channel with the video asset; Instagram channel with `metadata.instagram = {type: "reel", shouldShareToFeed: true}`. Caption: the approved one, as `rules.md` describes.
   Cover: pick the frame `rules.md` asks for (else a clear frame of the speaker), put its time in the edit list as `"cover": <seconds>` (render.py blanks captions for ~0.14 s there), re-render, and set `assets[0].video.metadata.thumbnailOffset` to that time in ms. The user approves the caption text word for word before scheduling.
4. Append a row per channel to `08_published/log.csv`. Start its `notes` with `scheduled <YYYY-MM-DD HH:MM> <zone, e.g. ET>; buffer <post id>`: Cutroom finds waiting posts by that.
5. After Buffer shows the posts as sent, delete the blob (`vercel blob del <pathname> --confirm-name <pathname>` after `set -a; source .env.local; set +a`).
