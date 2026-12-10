import SwiftUI

/// Round keypad key in the style of macOS FaceTime / Phone.
struct KeypadButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 58, height: 58)
            .background(Circle().fill(configuration.isPressed ? Color.secondary.opacity(0.35) : Color.secondary.opacity(0.14)))
            .contentShape(Circle())
    }
}

/// Large circular call / hang-up button.
struct CircleActionStyle: ButtonStyle {
    var color: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title2)
            .foregroundStyle(.white)
            .frame(width: 56, height: 56)
            .background(Circle().fill(color.opacity(configuration.isPressed ? 0.7 : 1)))
            .contentShape(Circle())
    }
}

struct StatusDot: View {
    let color: Color
    var body: some View { Circle().fill(color).frame(width: 8, height: 8) }
}

func formatDuration(_ t: TimeInterval) -> String {
    let s = Int(t)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                     : String(format: "%02d:%02d", s / 60, s % 60)
}

struct FeatureKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 7)
                .fill(Color.secondary.opacity(configuration.isPressed ? 0.3 : 0.12)))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.secondary.opacity(0.2)))
    }
}

/// Compact empty-state message that sits at the top of its pane rather than floating mid-window.
struct EmptyState: View {
    let title: String
    let systemImage: String
    var description: Text? = nil

    init(_ title: String, systemImage: String, description: Text? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
    }

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage).font(.system(size: 28)).foregroundStyle(.tertiary)
            Text(title).font(.headline).foregroundStyle(.secondary)
            if let description { description.font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center) }
        }
        .padding(.top, 28).padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
