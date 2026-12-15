import SwiftUI

#if !os(watchOS)
/// A slim A–Z strip for long alphabetical lists. Touch or drag along it to jump to a letter.
struct LetterIndexBar: View {
    let letters: [String]
    let onSelect: (String) -> Void
    @State private var active: String?

    var body: some View {
        GeometryReader { geo in
            let step = geo.size.height / CGFloat(max(letters.count, 1))
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { letter in
                    Text(letter)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(active == letter ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(maxWidth: .infinity, minHeight: step, maxHeight: step)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { value in
                    guard !letters.isEmpty else { return }
                    // The bar can move under the finger while a large title collapses, so measure from its current position.
                    let top = geo.frame(in: .global).minY
                    let i = min(max(Int((value.location.y - top) / max(step, 1)), 0), letters.count - 1)
                    guard letters[i] != active else { return }
                    active = letters[i]
                    onSelect(letters[i])
                }
                .onEnded { _ in active = nil }
            )
        }
        .frame(width: 18)
        .padding(.vertical, 6)
        .accessibilityElement()
        .accessibilityLabel("Section index")
        .accessibilityAdjustableAction { direction in
            guard !letters.isEmpty else { return }
            let next: Int
            if let current = active.flatMap({ letters.firstIndex(of: $0) }) {
                next = direction == .increment ? min(current + 1, letters.count - 1) : max(current - 1, 0)
            } else {
                next = 0
            }
            active = letters[next]
            onSelect(letters[next])
        }
    }
}
#endif
