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
                withAnimation(Codex.Motion.quick) { selection = option.value }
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
                            .fill(Codex.segmentThumb)
                            .shadow(color: Color.black.opacity(0.14), radius: 1.5, y: 0.5)
                            .matchedGeometryEffect(id: "thumb", in: thumbNamespace)
                    }
                }
                .contentShape(Capsule())
        }
        .focuslessButton()
        .accessibilityLabel(option.label)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
    }
}
