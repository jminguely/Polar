import SwiftUI

public struct AsyncArtworkView: View {
    public let urlString: String?
    public var size: CGFloat? = 56
    public var cornerRadius: CGFloat = 12

    public init(urlString: String?, size: CGFloat? = 56, cornerRadius: CGFloat = 12) {
        self.urlString = urlString
        self.size = size
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        Group {
            if let str = urlString, let url = URL(string: str) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    case .failure:
                        placeholderView
                    case .empty:
                        ZStack {
                            HelvetTheme.surfaceSubtle
                            ProgressView()
                                .tint(HelvetTheme.inkPrimary)
                                .scaleEffect(0.7)
                        }
                    @unknown default:
                        placeholderView
                    }
                }
            } else {
                placeholderView
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(HelvetTheme.hairline, lineWidth: HelvetTheme.hairlineWidth)
        )
    }

    private var placeholderView: some View {
        ZStack {
            HelvetTheme.surfaceSubtle
            Image(systemName: "headphones")
                .font(.system(size: (size ?? 56) * 0.4, weight: .semibold))
                .foregroundStyle(HelvetTheme.inkTertiary)
        }
    }
}
