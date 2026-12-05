# Alir — launch film (Indonesian, vertical)

GOAL:    an Indonesian Mac user understands in 30 s that Alir turns speech into text in any app,
         that it is free (they only pay a few cents to the speech provider), that they can donate,
         and where to download it.
OUTPUT:  HyperFrames, 1080 x 1920, 30 fps, MP4 for Reels / TikTok / Shorts / WhatsApp Status.
TIME:    30.5 s x 30 = 915 frames. The voiceover is the clock (ElevenLabs, Rizky, take A,
         placed at 0.25 s); every headline lands on the word that says it.

LOOK:    the app's own light mode, nothing else.
         ground #F2F2F5 (macOS window grey), flat, no texture; cards #FFFFFF, radius 28,
         1 px rgba(0,0,0,0.06) border, shadow 0 24 60 rgba(24,18,48,0.10).
         ink #1D1D1F, secondary #6E6E73, dimmed #B4B4BC.
         accent = the app's bloom palette only (#5B8CFF #7C5CFF #C45CFF #FF6B9D #FFB86B):
         inside the pill (bottom-centre bloom, as in the app), on ONE headline word per shot,
         and rising from the bottom edge on the reveal and end card.
         Display: Inter 900, 100-300 px, tracking -0.045em. Body: Inter 700, 44-60 px.
         Product type at least 26 px.
         Layout: left-aligned on x = 120 (end card centred). Below y 840 content <= 660 px wide.
OBJECTS: the floating pill (white capsule, app icon + caption, bloom rising from its bottom
         centre), an fn keycap (white, rounded 28, "fn" + globe), the Notes card, the real app
         icons (exported from this Mac), the real QRIS code, the Provider card rebuilt with its
         real labels (Soniox, Recommended, the $1 note), the Support card's real copy.
MOTION:  enter power3.out 0.45 s; spring back.out(1.5) for icons and keys; wipes expo.out 0.5 s;
         exit power2.in 0.28 s. Stagger 2 frames. One hero move per shot.
SHOTS:
  0.00-4.90  hook   "Capek ngetik?" on screen at frame 0; a Notes card types slowly, with a
                    typo and backspace; "Pikiran kamu lebih cepat dari jari." lands on "pikiran".
  4.90-6.50  reveal "Kenalin," + the real icon springs in; wordmark "Alir" wipes on "Alir".
  6.50-10.65 demo   "Tahan fn." (key presses) / "Bicara." (pill grows, bloom rises, words glide)
                    / "Lepas." (key up) -> the sentence lands in the Notes card at once.
  10.65-11.90 apps  "Di aplikasi apa pun." + 9 real app icons pop in.
  11.90-14.85 lang  "Indonesia. / English. / Campur." each with a pill caption in that language.
  14.85-19.15 free  "Gratis." / "Open source." / "Kamu cuma bayar layanan suaranya." + Support card.
  19.15-22.25 cost  "$1" top up di Soniox, "≈ 8 jam dikte", Provider card with the $1 note.
  22.25-25.80 donate "Suka Alir?" / QRIS card (scannable) / GitHub Sponsors row.
  25.80-30.50 end   centred icon + "Alir", "Gratis untuk Mac", github.com/ahmadghaisanfad2/alir.
SOUND:   bed bgm_001 (upbeat warm product launch, 100-110 BPM) at 0.16 under the voice, fades
         out 1.5 s; whoosh on the four big cuts (two takes alternating), soft key on typing and
         the fn press, pop on paste / icon grid / "$1", one riser into the end-card mark.
BANNED:  dark void; glow outside the brand bloom; glass cards; mesh gradients; serif display;
         numbered labels; monospace caps; corner labels; three cards in a row; a title over a
         dimmed screenshot; logo docked in a corner; everything fading in at once; text moving
         while read; invented UI (every label is the app's own).
QA:      0.0 (hook readable as thumbnail), 3.5 (typo state), 6.0 (lockup), 8.0 (pill live with
         bloom), 9.8 (pasted text), 11.6 (icon grid), 14.5 (three pills), 17.5 (free + card),
         21.5 ($1 + note highlighted), 25.0 (QR + Sponsors), 29.5 (end card).
