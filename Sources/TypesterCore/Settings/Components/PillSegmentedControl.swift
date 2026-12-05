import SwiftUI

/// Pill-shaped segmented control: a soft capsule track with the selected
/// segment lifted onto a white (or raised grey, in dark) capsule.
///
/// Segments share the width equally; labels tighten instead of wrapping so
/// five provider names still fit on one line.
struct PillSegmentedControl<Option: Hashable>: View {
    let options: [(label: String, value: Option)]
    @Binding var selection: Option

    @Namespace private var thumbNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                segment(option)
            }
        }
        .padding(2)
        .background(Capsule(style: .continuous).fill(Codex.surfaceInset))
        .overlay(CapsuleBorder(color: Codex.cardBorder))
        .accessibilityElement(children: .contain)
    }

    private func segment(_ option: (label: String, value: Option)) -> some View {
        let isActive = option.value == selection
        return Button {
            guard selection != option.value else { return }
            if reduceMotion {
                selection = option.value
            } else {
                // Springy thumb slide, matching the bubble motion elsewhere.
                withAnimation(Bubble.Motion.hover) { selection = option.value }
            }
        } label: {
            Text(option.label)
                .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? Codex.text : Codex.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .frame(maxWidth: .infinity)
                .background {
                    if isActive {
                        Capsule(style: .continuous)
                            .fill(LinearGradient(colors: [Bubble.faceTop, Bubble.faceBottom], startPoint: .top, endPoint: .bottom))
                            .overlay(
                                Capsule(style: .continuous).stroke(
                                    LinearGradient(colors: [Bubble.rim, .clear], startPoint: .top, endPoint: .center),
                                    lineWidth: 1
                                )
                            )
                            .shadow(color: Color.black.opacity(0.14), radius: 1.5, y: 0.5)
                            .shadow(color: Bubble.shadowFar, radius: 4, y: 2)
                            .matchedGeometryEffect(id: "thumb", in: thumbNamespace)
                    }
                }
                .contentShape(Capsule())
        }
        .bubblePressButton(scale: 0.96)
        .accessibilityLabel(option.label)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
    }
}
