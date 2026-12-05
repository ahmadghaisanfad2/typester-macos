# Alir — README demo (silent loop)

GOAL:    a GitHub visitor sees in one ~14 s loop what Alir does: hold fn, speak, release, the
         words land in the focused app. English first, then a short Indonesian beat (bilingual).
OUTPUT:  HyperFrames 1920x1080 @ 30 fps -> out/alir-readme-demo.mp4 -> ../../Assets/demo.gif
         (960x540, 20 fps, palettegen/paletteuse, infinite loop). Silent, no logo card.
TIME:    13.6 s. Frame 0 == last frame (empty note, caret on line 1, no pill, no key hint).
LOOK:    ground #F2F2F5; Notes window #FFF radius 28, 1 px rgba(0,0,0,.06), shadow 0 24 60
         rgba(24,18,48,.10); ink #1D1D1F, secondary #6E6E73; Inter 400/700.
         Accent only the bloom palette #5B8CFF #7C5CFF #C45CFF #FF6B9D #FFB86B (pill bloom,
         caret, paste highlight). Traffic lights neutral grey.
OBJECTS: Notes window (sidebar + editor), "Hold"/"Release" + fn keycap, the floating pill
         (Notes icon + live caption, bloom along the bottom edge) centred above where the Dock is.
BEATS:   0.0 empty note, caret blinking
         0.45 key hint "Hold [fn]" pops in; 1.1 key down, pill appears (icon + "Notes")
         1.65-4.3 caption builds word by word; pill widens with the words, then the line glides
                  left with a soft left-edge fade; newest words grey, settle to ink
         5.0 key up, label "Release", bloom settles, pill shrinks away
         5.5 sentence lands in the note at the caret (violet highlight fades)
         6.3 caret drops to a new line, label back to "Hold"
         6.5-8.6 second dictation: "Halo, rapat kita mundur ke jam tiga ya."
         9.3 release; 9.8 lands on the second line; 10.5 key hint leaves
         12.7 dictated text fades; 13.1 caret back on line 1 -> loop
MOTION:  enter power3.out 0.3-0.45 s; keycap back.out(1.6); exits power2.in 0.25-0.3 s.
         Pill width = clip-path driven by the --ins CSS variable (never a jump).
BANNED:  music, voiceover, logo end card, glow outside the pill bloom, dark void, invented UI.
