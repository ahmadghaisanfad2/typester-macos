# Review — README demo

- Calls: one continuous Notes scene; pill grows with each word, then glides (as the real HUD does);
  bilingual beat lands on a second line; loop closes by fading the dictated text, so frame 0 ==
  last frame.
- Measured: `check --json` passes (only info `audio_none`, silent on purpose). Snapshots at
  0, 0.9, 1.3-5.6 (pill transitions), 6.0, 7.6, 9.0, 10.3, 12.9, 13.35, 13.55; frames of the final
  GIF (0, 3 s, 4.3 s, 9 s, 11.8 s, last) checked by eye.
- Fixed during review: clip-path string tween lost the rounded corners on exit (GSAP read a
  shortened computed value) -> now a CSS variable; bloom too dense in the narrow pill -> lobes
  shorter and softer; second sentence held too briefly -> loop lengthened to 13.6 s.
- Kept on purpose: sidebar/date chrome under the 28 px type floor (marked data-layout-ignore; it
  is texture, not reading text).
- Weakest moment: the narrow pill at 1.7-2.0 s, where the bloom is still dense behind the first
  grey word. With more time: tie the bloom height to a scripted voice level per word.
