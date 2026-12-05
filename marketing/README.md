# Alir launch kit

- `out/alir-launch-id.mp4`: the launch video (Indonesian voiceover, 1080×1920, 30.5 s), ready to post.
- `launch-captions.md`: captions in Indonesian and English for Instagram, TikTok, X/Threads and WhatsApp.
- `launch-video/`: the editable [HyperFrames](https://hyperframes.heygen.com) project the video was rendered from.
  `SPEC.md` is the shot plan, `REVIEW.md` the last review notes.

## Re-rendering

The voiceover (ElevenLabs, voice "Rizky") and all visuals are in the repo. The music and sound
effects are not: they come from the HeyGen catalog and are licensed for use in the video only.
Before re-rendering, fetch a bed and effects into `launch-video/assets/audio/` with the names
`index.html` expects (`music.wav`, `whoosh-a.mp3`, `whoosh-b.mp3`, `pop.mp3`, `key.mp3`,
`reveal.mp3`), for example with `npx hyperframes media-use resolve --type bgm|sfx`, then:

```bash
cd marketing/launch-video && npx hyperframes render --output ../out/alir-launch-id.mp4
```

App screenshots in `launch-video/assets/app/` come from the app's own snapshot mode
(`TYPESTER_DEMO=settings TYPESTER_PANE=provider TYPESTER_SNAPSHOT=…`). App icons in
`assets/icons/` are the apps' own icons, shown to illustrate "works in any app".
