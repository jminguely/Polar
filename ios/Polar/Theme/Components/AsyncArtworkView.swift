import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public struct AsyncArtworkView: View {
    public let urlString: String?
    public var size: CGFloat? = 56
    public var cornerRadius: CGFloat = 14
    public var isCircular: Bool = false

    public init(urlString: String?, size: CGFloat? = 56, cornerRadius: CGFloat = 14, isCircular: Bool = false) {
        self.urlString = urlString
        self.size = size
        self.cornerRadius = cornerRadius
        self.isCircular = isCircular
    }

    public var body: some View {
        Group {
            if let str = urlString, let url = URL(string: str) {
                if url.isFileURL, let localImg = loadLocalImage(url: url) {
                    localImg
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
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
                                HelvetTheme.surface
                                ProgressView()
                                    .tint(HelvetTheme.inkTertiary)
                                    .scaleEffect(0.7)
                            }
                        @unknown default:
                            placeholderView
                        }
                    }
                }
            } else {
                placeholderView
            }
        }
        .frame(width: size, height: size)
        .clipShape(artworkShape)
    }

    private var artworkShape: AnyShape {
        if isCircular {
            return AnyShape(Circle())
        }
        return AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private func loadLocalImage(url: URL) -> Image? {
        #if canImport(UIKit)
        guard let ui = UIImage(contentsOfFile: url.path) else { return nil }
        return Image(uiImage: ui)
        #else
        return nil
        #endif
    }

    private var placeholderView: some View {
        ZStack {
            HelvetTheme.surface
            Image(systemName: "headphones")
                .symbolVariant(.fill)
                .font(.system(size: (size ?? 56) * 0.38, weight: .semibold))
                .foregroundStyle(HelvetTheme.inkTertiary)
        }
    }
}
