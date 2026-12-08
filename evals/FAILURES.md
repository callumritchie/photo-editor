# Assist failure modes

Found by error analysis on eval runs (and, later, your own Assist log). Each mode has a definition, examples, how often it showed up, and what was done about it. Code checks catch the ones that can be checked; see `README.md`.

## Run 1 (2026-12-02, Sonnet 5.5, 46 cases, $0.45): 41 passed

### F1. Temperature moved the wrong way to fix a cast
- **What:** asked to remove an orange cast, Claude *raises* the Temperature setting. Its explanation shows the cause: "Raised temperature to 4700 K to cool the orange cast". It's mixing up the physics (higher-Kelvin light is bluer) with the editor's slider (a higher value makes the photo warmer).
- **Examples:** d01 "this is way too orange, fix the white balance" (+955 K); c02, the coach on the same tungsten photo (+555 K) after correctly noting a "strong warm cast".
- **Not affected:** a plain "cooler" (d19, turn 1) went the right way. The flip comes with *correcting a cast*.
- **How often:** 2 of the 3 cases asking for a cooler result.
- **Fix:** a rule in the describe and coach prompts saying that Temperature is the editor's setting, that higher is warmer, and that an orange cast is fixed by lowering it.
- **Check:** `dir temperature-` (d01, d19), coach `any down temperature` (c02).

### F2. A follow-up that needs nothing new drops the earlier change
- **What:** a follow-up that adds a constraint already met comes back empty, which throws away the first answer's changes. In the app, the empty answer also replaced the suggestions on screen with a message.
- **Example:** d19 "cooler" then "keep the skin tones natural": the reply was "No people in this photo… the sliders are left as they are", with no changes, so the cooling was lost.
- **How often:** 1 of the 4 follow-up cases.
- **Fix:**
  - prompt: if a follow-up needs nothing new, repeat the previous changes; return none only when asked to undo everything;
  - app: an empty follow-up answer keeps the suggestions on screen and adds the reply to the thread.
- **Check:** `dir temperature-` on the last turn (d19).

### F3. Reframing without the word "crop" isn't treated as a crop
- **What:** with a selection, "put this in the middle of the frame" was refused ("Sliders can't move the subject; a crop would be needed"), although Claude can propose a crop.
- **Example:** s10.
- **How often:** 1 of the 3 crop cases. The two that said "crop" or "centre the crop" worked.
- **Fix:** the selection rules now say that centring, "in the middle", more room, and reframing are all crops, even without the word "crop".
- **Check:** `crop`, `crop contains`, `crop centred` (s10).

### Not a failure: k08
"Portraits with soft focus" used `subject contains person` rather than `faces > 0`. That's a reasonable reading. The case was too strict and now accepts either.

### F4. The crop helper threw away or misplaced Claude's crops
These were bugs in our own code (`check_crop` in `crates/assist/src/lib.rs`), found when run 2 made Claude crop:
- **s10:** Claude trimmed only the sides ("cropped in from the sides…"). The helper kept the preview's shape by squaring the crop up to its *longer* side, which made it the whole frame, and then dropped it as "no crop".
- **s02:** Claude proposed a 95% crop for "centre the crop on this". Nothing that large can be centred on that object, so the helper moved it back inside the frame off-centre (by 0.11).
- **Fix:** the shape now comes from the *shorter* side, grown to hold the selection with 5% room. When asked to centre, the crop shrinks until it fits centred, as long as it still holds the selection. Covered by unit tests in `crops_keep_the_shape_and_centre_on_the_selection`.

## Run 2 (after the F1–F3 prompt fixes, $0.43): 43 of 46
- Describe went to 20 of 20, so F1 and F2 are fixed there.
- The coach still raised Temperature on the orange photo (c02). A rule at the end of the prompt wasn't enough. The direction now sits next to the number Claude reads: "warm lean +52.8 (an orange cast: lower Temperature to correct it)", and the slider table says "Temperature (higher = warmer)".
- F4 showed up (s02, s10).

## Run 3 ($0.42): 46 of 46
- All checks pass.
- Total spent on the three runs: $1.30.
- Each case ran once. Claude isn't deterministic, so a single pass doesn't show the fix holds every time. When a mode matters, re-run its cases a few times: delete their cache files and run `--live --suite …`.

## Your review of run 3 (18 notes, 7 suggestions: 6 accepted, 1 dismissed)

### F5. The explanation describes a change that wasn't made
- **What:** the explanation names a slider that didn't change.
- **Examples:** d17 "dropped the extra contrast"; s08 "nudged tint".
- **Fix:** the prompt now says to mention only sliders this answer changes, or an earlier change it is keeping.
- **Check:** `explanation matches changes`. It skips clauses that say a slider was left, kept or untouched, or that describe the photo ("deep shadows").

### F6. Follow-ups don't fit the photo
- **What:** follow-ups about skin tones on a painting or a still life (d07, d18). In general they read as a tour of app features, not the next improvement (your note on d12).
- **Fix:** the prompt now asks for the next improvements a photographer would recommend, about what is actually in the photo.
- **Check:** `follow-ups fit the photo`. No skin, portrait or people words unless the case is marked `people`.

### F7. The coach judges sharpness from a small preview
- **What:** the coach suggested +40 sharpening after judging softness on a 1024 px preview (c02, c04).
- **Fix:** sharpening and noise reduction are no longer among the coach's sliders.

### F8. "Square" wasn't square
- **What:** "crop square" came back as a tall crop (s04). The crop helper treated named ratios as fractions of the preview, not pixels.
- **Fix:** the preview's aspect ratio is now sent with the request (by the app, and stored in the eval cache), and named ratios are exact in pixels. Unit test: `named_ratios_are_exact_in_pixels`.

### F9. Edits too subtle to see
- **What:** you found global edits too subtle on d03 "make it pop", d06 "tone down the greens a little", and the coach on c03 and c04. The prompt's "prefer small, natural moves" was the likely cause: your taste is bolder.
- **Fix:** the prompts now ask for changes visible at a glance, scaled to the wording ("a touch" gentle, no qualifier clear, "pop" bold).
- **Check:** `pe eval review` measures each after against its before (the mean colour change; selections measured inside the box) and compares it with a minimum that depends on the wording. The minimums were fitted to your 12 labels: small 2.5, none 4, strong 8, vague look 12, coach 10. They separate your labels perfectly, but 12 labels is too few to trust, and the selection minimum (5) has no labels yet.
- **Correction:** your notes on s01, s03, s05 and s06 were made on previews that didn't render masks, so their afters were identical by construction. The previews render masks now, and those four need another look.

### F1 again: the Temperature direction came back (run 4)
- **What:** after the prompt fixes, run 4 had d01 "cooled from 3745 K to 5200 K", and the coach still warmed c06. Prompt wording wasn't enough against Claude's sense that Kelvin is the colour of the light.
- **Fix (structural):** Claude no longer sees Kelvin. White balance is offered as **Warmth**, −100…+100, where 0 is the current setting and positive is warmer. Fixtone converts it to Temperature (1.5 mired per unit), and older answers in Kelvin are still accepted. Unit test: `warmth_is_offered_instead_of_kelvin_and_converted_back`.
- **Check:** coach `cast corrected the right way`. On a warm photo, the coach must not raise Temperature.

### Checking the checks (run 4)
Of run 4's 9 failures, 5 were false alarms from the new checks:
- "deep shadows" describes the photo, not a slider;
- colour-mixer saturation (`hsl.saturation.3`) counts as saturation;
- "leaving the highlights … alone" means it was kept;
- "rock face" and a toy's face aren't people.

All five were fixed, with unit tests. Also, d07's limit of 25 saturation came from me, not from you, so it went up to 35 in line with F9.

## Run 4 ($0.44): 37 of 46 (5 of the 9 failures were check false alarms)
## Run 5 ($0.44): 46 of 46 on every check
- Spent on five runs: $2.17.
- Visibility: 22 of 26 visible enough. The ones flagged are d06 (2.4 against 2.5, borderline), the coach on c03 (3.9 against 10), and the selections s08 and s09 (2.0 and 2.5 against a provisional 5).

## Your review of run 5
- d06 is still too subtle (you accepted it), and the visibility check agrees.
- s01 is still too subtle with masks drawn (accepted). The check measured it as visible, so it missed this one.
- s08, s09 and the coach on c03 look fine to you, but the check had flagged them.
- **Conclusion:** the pixel measure tracks your judgement on describe edits, but not on coach or selection edits (the coach on c03 at 3.9 looks fine, while c04 at 6.7 was too subtle). From now on the visibility verdict covers describe only; coach and selection numbers are reported without a pass/fail.

## Stability of F1 (Warmth)
- d01, d19, c02 and c06 were re-run three times after run 5 ($0.14).
- They cooled every time: 16 of 16 across the four runs, with steady sizes (d01 −615 to −687 K).
- With Kelvin, the same four cases went the wrong way in 4 of their 12 answers across runs 1 to 4.

## Run 6 (inspector section names changed, $0.48): 45 of 46
- Only the section names in the slider table changed, so every case was asked again.
- c02: the coach cited shadow clipping at 0.10% as evidence ("clipping is real" failed). Asked once more, it passed. Watch for this on the held-out set.
- The collections prompt still used an old name for auto collections; after the fix, collections were asked again: 10 of 10 ($0.03).

## Run 7 (notes became "worth trying next", $0.38): describe 20 of 20, selection 10 of 10
- The notes rule now asks for up to three further improvements the answer does not make, in place of notes on where the change shows most (the AI assist redesign).
- New check, `notes are next steps`: no note opens with a past-tense edit verb ("Lifted…") or says what the photo "now" looks like. 30 of 30.

## Audit (eval-audit, 2026-12-02)
In order of impact:
1. **The prompts were tuned on the same cases that score them.** Every fix (F1–F9) was made and confirmed on these 46 cases, so the 46 of 46 is partly fitted. **Fix:** a held-out set of about 15 new cases (generate-synthetic-data, new tuples and phrasings, white-balance casts above all), run before the next prompt change and never used to tune.
2. **The cases are synthetic, and the Assist log is still empty.** Real use may fail in ways these cases don't. **Fix:** after a week or two of normal use, run `pe eval traces`, look for answers you discarded or followed up, and review those in the app (error-discovery).
3. **Each case runs once.** Only F1 has been re-run. **Fix:** before trusting a mode is gone, re-run its cases 3 times (about $0.05 a time).
4. **Only Sonnet 5.5 is tested.** The app also offers Opus and Haiku. **Fix:** `pe eval run --live --model claude-haiku-5-5` once (about $0.10) and once on Opus (about $1).
5. **The visibility check is calibrated on about 16 labels.** It's only a verdict for describe edits, and isn't a gate in `cargo test`. **Fix:** keep labelling in the review app; trust it as a gate once about 20 pass and about 20 fail labels give a true-positive and true-negative rate.
6. **The heuristic checks** (explanation matches changes, follow-ups fit the photo) produced 5 false alarms on their first real outing. They now have unit tests for each, and should be watched on the held-out set.
7. **Selection previews draw a soft ellipse, not the object outline** (SAM isn't available to the eval runner), so a reviewer sees an approximation of the mask.
- **OK:**
  - every check is binary; code checks where possible, and since 2026-12-05 two LLM judges validated against my labels;
  - the failure modes come from observed traces, not a generic list;
  - you, the only user, are the reviewer;
  - the review shows the whole conversation with before and after;
  - the cache fingerprint marks every case stale after a prompt change.

## LLM judges (2026-12-05)

Three judges were labelled and tuned; pins and coach passed an unseen test (see `judges/README.md`).
Their first run over all 46 cached answers ($0.23):

| Judge | Items | Judge Pass | Corrected | 95% CI |
|---|---|---|---|---|
| Pins on the named thing | 51 | 90% | 97% | 83–100% |
| Coach observation is true | 18 | 67% | 73% | 67–95% |

### F10. A pin on the object in front of the surface it names
3 of the 5 pins judged off-target sit on something in front of the large surface the note is about: the hairdryer cable instead of the worktop (d01, d19), the soap dispenser instead of the wall (s08). The other two are on the wrong part of the right object (inside the sign rather than on its red edge, d07; on a colour patch rather than the grey row, d11).
Tried (2026-12-05): a prompt rule to put the point on a clear part of the named thing, never on an object in front of it. **No change**: pins 90% raw / 96% corrected after, against 90% / 97% before, and my spot-check of the new answers still failed 3 of 8 real pins (the soap dispenser for "the wall", sky for "the cliff face"). The model can't place a point that precisely from a preview. **Open.** The next fix is in code: snap the pin onto the named thing with the on-device object finder.

### F11. The coach calls normal exposure "dark"
4 of the 6 coach observations judged false read an average brightness of 68–91 as "dark", "dim" or "heavy" on photos that look normally exposed (the mural c06, the dunes c03, the bathroom c02). The other two call a vivid sky flat (c03) and give a painting an orange cast it doesn't have (c06).
**Fixed** (2026-12-05), in two tries:
- First rule, "dark/dim only when it looks underexposed": dark claims went from 4 to 1, but "flat" took their place (3 new).
- Second rule: tone words only when a viewer would say so at a glance; a cast only on what should be neutral; fewer observations for a photo that already looks good.

Coach 67% raw / 73% corrected before, 91% / 100% after (95% CI 91–100%), with 11 observations instead of 16–18. Code checks stayed 46/46.

Caveat: measured on the same 6 coach cases that surfaced it. My spot-check passed all 6 new observations and the judge agreed on every one, but none were fails, so the judge's catch rate on new answers is untested.

### Do the judges still hold after the prompt change?
Spot-check on 16 new answers (10 pins, 6 coach), labelled blind: the judges agreed with every label (pins 5/5 Pass and 5/5 Fail, coach 6/6 Pass).

### A judge that couldn't be trusted
"Does the result match the request" was retired after three tests (last: TPR 89%, TNR 22% on 20 fresh whole-photo items). My own idea of "too subtle" moved between labelling sessions, and some of my fails were about one turn of a conversation, which the judge can't see. Both stay with code: the visibility measure and the follow-up checks.

### What labelling taught
- "Too subtle" is the main way a real edit fails (5 of 8 real match fails in the first set).
- Coach advice is taste: half the coach observations got Unsure. Only the description is checkable.
- Labels drift: two pairs of near-identical answers got opposite labels and were made consistent.

## Still to review with you

- Once you've used Assist for a while, review your own Assist log the same way (audit 2).
- Add a held-out set before the next prompt change (audit 1).
