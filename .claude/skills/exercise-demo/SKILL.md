---
name: exercise-demo
description: Make the app's exercise demo clips in batches (FIT-348). Each one is a short, silent, seamless loop of one rep with perfect form, done by our faceless grey training figure, with the working muscles glowing. The job list comes from Resources/Seed/exercises.json, a run can stop and resume without paying twice, and a person approves every clip before it ships. Use when asked for "exercise demo videos", "demo clips", "how-to videos for each exercise", "more demos", or "/exercise-demo".
---

# Exercise demos

One clip per exercise: 720x720, 30fps, H.264, no audio, about 4.6s. The last frame fades into the first, so it loops without a jump. The app plays it in place of the start and end photos on the how-to sheet (`ExerciseDemos`, `LoopingVideo`).

**The look is ours.** `assets/style_full.png` and `assets/style_close.png` were made from text-only prompts, with no outside images, and `STYLE` in `scripts/manifest.py` uses the same words. Keep the two things the author asked for: the figure is **faceless**, and **the working muscles glow**. Don't add reference images or prompt text from other people's work.

## What you need
- **Higgsfield MCP:** stills (`gpt_image_2_6`) and animation (`seedance_2_5`). Add it with `claude mcp add --transport http --scope user higgsfield https://mcp.higgsfield.ai/mcp`, then sign in through `/mcp`.
- **ffmpeg** and **Python 3**.

## Steps

1. **Workdir.** Make a folder with `stills/ clips/ out/` in it, outside the repo (the scratchpad is fine).

2. **Manifest.** Build the job list from the catalog, from the repo root:
   ```
   python3 .claude/skills/exercise-demo/scripts/manifest.py build --catalog Resources/Seed/exercises.json \
       --photos Resources/Seed/exercise-photos.json --slugs goblet-squat,push-up <workdir>/demos.json
   ```
   `--slugs-from Resources/Seed/exercise-videos.json` gives the program exercises, and no slugs means the whole catalog. Each entry has its prompts, its pose reference URLs, `duration` and a `status`. Running `build` again only adds slugs. Edit a prompt in `demos.json` by hand when an exercise needs it. `manifest.py status <workdir>/demos.json` shows where the batch is.

3. **References.** Upload `assets/style_full.png` and `assets/style_close.png` once with `media_upload` (PUT the bytes with the `If-None-Match: *` header it signs, then `media_confirm`), and reuse their ids for the whole batch. For each exercise, import the first of its `pose_refs` (free-exercise-db, public domain, the start position) with `media_import_url`. It is the third reference the still prompt talks about. **Look at it:** free-exercise-db sometimes uses other equipment than our entry (its goblet squat has a kettlebell), so say "holding X instead of Y" in the still prompt. An entry with no pose refs says so in `note`. For those, drop "matching the pose of the third reference image" from the prompt and check the pose carefully.

4. **Stills.** For each `todo` entry, run `gpt_image_2_6` at 1:1 with the `still_prompt` and the three references. Save the result to `stills/<slug>.png` and look at it:
   - the right muscles glow (see **Which muscles glow** below);
   - the equipment matches the exercise;
   - the start pose is correct;
   - the whole figure is in frame with a margin.

   Regenerate until it's right. Then set `still_job` to the job id and `status` to `still`. Submit in waves of 8 or fewer, because Higgsfield returns 429 at about 9 running jobs.

5. **Clips.** For each `still` entry, run `seedance_2_5` with:
   - `mode: omni_reference`, and the still's job id as both `start_image` and `end_image`, so the rep ends where it started;
   - `aspect_ratio: 1:1`, `resolution: 720p`, `generate_audio: false`;
   - the entry's `duration` and its `motion_prompt`.

   Download the result to `clips/<slug>.mp4`, then set `clip_job` and `status: clip`.

6. **Encode.** `python3 .claude/skills/exercise-demo/scripts/encode.py clips/<slug>.mp4 out/` writes `out/<slug>.mp4` (the loop) and `out/<slug>.jpg` (a contact sheet at 2 frames a second).

7. **Review: every clip, by a person.** It's a form demo, and a clip that teaches bad form is worse than none. Show the person the contact sheet and the clip, and check:
   - **Form:** joint angles, bar or dumbbell path, grip, depth, back position. Compare against the pose refs and the cues.
   - **Rep:** one full rep that ends where it started, so the loop doesn't jump.
   - **Look:** faceless, the right muscles glow, the equipment stays the same, no camera move, no cut, no text, no extra limbs.

   If the person approves, set `status` to `approved` and `clip_file` to `out/<slug>.mp4`. Otherwise set it to `rejected` with the reason in `note`, fix the prompt, set the entry back to `todo` or `still`, and run it again.

8. **Ship.** Each approved exercise needs **two** objects next to each other in the bucket behind the site's
   `/exercises/*` route: `exercises/demos/<slug>.mp4` (content type `video/mp4`) and `exercises/demos/<slug>.jpg`
   (`image/jpeg`), the poster `ExerciseDemos.poster` loads before the clip plays. **The poster is not
   `out/<slug>.jpg`** — that one is the review contact sheet, 1800x180. Cut a real poster from the loop's first
   frame: `ffmpeg -i out/<slug>.mp4 -vframes 1 -q:v 3 posters/<slug>.jpg` (720x720, about 20 KB). The buckets are the
   `CardsBucket` output of `AICoach-prod` and `AICoach-dev`; upload to both, then check a URL returns 200. Then add
   the batch to the app's list, which keeps the slugs earlier batches shipped:
   ```
   python3 .claude/skills/exercise-demo/scripts/manifest.py export <workdir>/demos.json Resources/Seed/exercise-demos.json
   ```
   Last, from the repo root: `scripts/demo-photos.sh` (the offline fallback), raise the floor in
   `ExercisePhotosTests.demoExercisesShipTheirPhotos` to the new count, and run the repo's Verify checks.

## Which muscles glow

The glow is the exercise's `muscles_primary` attribute in `Resources/Seed/exercises.json`, and only that:
`manifest.py` drops `muscles_secondary`. So a hip thrust lights the glutes and leaves the hamstrings grey, and
a squat lights the quads alone. **Primary only is the convention** (Maxwell, 2026-12-04): one clear answer to
"what am I working" beats anatomical completeness, and widening it is not worth re-rendering clips for.

Those values came from free-exercise-db through `ExerciseDBImporter`, so a few are odd. Its "middle back" is
mapped to `rhomboids`, which makes every row glow a narrow patch between the shoulder blades while the lats stay
grey; some entries list stray secondaries (a hip thrust "works the calves"). The same attribute drives the
program designer's muscle balance (`TrainingGenerator`) and is what Claude sees as `muscles` over MCP, so don't
correct the catalog to fix a glow. Override the entry's `muscles` and its two prompts in `demos.json` by hand.

## Cost (Higgsfield credits, Dec 2026)

| Item | Charged | Net after cashback |
|---|---|---|
| a still, `gpt_image_2_6` | 0.75 | 0.75 |
| a 5s clip, Seedance 2.5 at 720p (7/s) | 35 | 17.5 |
| **per exercise, with one retry** | **about 71** | **about 36** |

Seedance jobs on the Ultra plan earn 50% back as cashback credits; stills don't. Quote before a wave with
`estimate_video_cost`, and read the balance with `balance`: the charge lands first and the cashback follows
each completed job. 44 exercises cost about 3,100 charged, about 1,600 net. The whole 700-exercise catalog is
about 50,000 charged, plus retries.

## Gotchas
- **Free-trial ("unlim") generations cover only some settings.** Pass `use_unlim: true` only when the person asks for it. In Nov 2026 the trial covered `gpt_image_2_6` at its default quality and resolution (1024x1024), and `seedance_2_5` only at `resolution: 480p` (a 640x640 square). Anything above that is refused, not charged. Trial clips also come with an audio track, which `encode.py` strips.
- **Keep the camera still.** Camera moves make the loop jump. The motion prompt says "Locked-off static camera". Keep that line.
- **Cable and machine moves are the weakest.** The model invents pulleys and seats. Do them last, and if one won't come out right, leave that exercise on photos.
- **Seedance outputs 24fps.** `encode.py` converts to 30.
- **Seedance zooms in past the still.** On a tall standing exercise the clip is framed tighter than the start image,
  so the top of the head can clip the frame even when the still had a margin. Leave extra headroom in the still.
- **The glow can blow out to white** at the bottom of a rep, where the prompt asks it to pulse brightest. It reads
  as a flare rather than a muscle. Not worth a retry on its own; mention it when showing the clip.
