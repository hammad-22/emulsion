#if os(iOS)
    import SwiftUI
    import UIKit

    struct ZoomablePhoto: UIViewRepresentable {
        let image: CGImage
        let onZoom: (CGFloat) -> Void

        func makeUIView(context: Context) -> PhotoScrollView { PhotoScrollView() }

        func updateUIView(_ view: PhotoScrollView, context: Context) {
            view.onZoom = onZoom
            view.show(image)
        }
    }

    final class PhotoScrollView: UIScrollView, UIScrollViewDelegate {
        static let detailScale: CGFloat = 2

        var onZoom: ((CGFloat) -> Void)?
        private let photo = UIImageView()
        private var viewport = CGSize.zero
        private var aspectRatio: CGFloat?
        /// Renders of one framing at different sizes round to slightly different shapes; a crop or turn differs by more.
        private static let aspectRatioTolerance: CGFloat = 0.01
        private var needsPhotoLayout = false
        private static let maximumScale: CGFloat = 4

        init() {
            super.init(frame: .zero)
            delegate = self
            addSubview(photo)
            photo.contentMode = .scaleAspectFit
            minimumZoomScale = 1
            maximumZoomScale = Self.maximumScale
            contentInsetAdjustmentBehavior = .never
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            panGestureRecognizer.isEnabled = false
            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
            doubleTap.numberOfTapsRequired = 2
            addGestureRecognizer(doubleTap)
            isAccessibilityElement = true
            accessibilityTraits = [.image, .adjustable]
            updateZoomValue()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        func show(_ image: CGImage) {
            guard photo.image?.cgImage !== image else { return }
            photo.image = UIImage(cgImage: image)
            let shape = CGFloat(image.width) / CGFloat(image.height)
            if let aspectRatio, abs(shape / aspectRatio - 1) <= Self.aspectRatioTolerance { return }
            aspectRatio = shape
            needsPhotoLayout = true
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard viewport != bounds.size || needsPhotoLayout, bounds.width > 0, bounds.height > 0, let aspectRatio else { return }
            needsPhotoLayout = false

            let oldSize = photo.bounds.size
            let oldCenter = convert(
                CGPoint(x: bounds.minX + viewport.width / 2, y: bounds.minY + viewport.height / 2), to: photo)
            let relativeCenter = CGPoint(
                x: oldSize.width > 0 ? oldCenter.x / oldSize.width : 0.5,
                y: oldSize.height > 0 ? oldCenter.y / oldSize.height : 0.5)
            let scale = zoomScale
            viewport = bounds.size
            let width = min(viewport.width, viewport.height * aspectRatio)
            setZoomScale(minimumZoomScale, animated: false)
            photo.frame = CGRect(x: 0, y: 0, width: width, height: width / aspectRatio)
            contentSize = photo.bounds.size
            centerPhoto()
            if scale > minimumZoomScale {
                moveZoom(
                    to: scale, around: CGPoint(x: relativeCenter.x * width, y: relativeCenter.y * photo.bounds.height), animated: false)
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centerPhoto()
            panGestureRecognizer.isEnabled = zoomScale > minimumZoomScale
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            updateZoomValue()
            onZoom?(scale)
        }

        override func accessibilityIncrement() {
            moveZoom(to: min(zoomScale * Self.detailScale, maximumZoomScale), around: viewportCenter)
        }

        override func accessibilityDecrement() {
            moveZoom(to: max(zoomScale / Self.detailScale, minimumZoomScale), around: viewportCenter)
        }

        @objc private func toggleZoom(_ recognizer: UITapGestureRecognizer) {
            let scale = zoomScale > minimumZoomScale ? minimumZoomScale : Self.detailScale
            moveZoom(to: scale, around: recognizer.location(in: photo))
        }

        private var viewportCenter: CGPoint {
            convert(CGPoint(x: bounds.midX, y: bounds.midY), to: photo)
        }

        private func moveZoom(to scale: CGFloat, around point: CGPoint, animated: Bool = true) {
            guard viewport.width > 0, viewport.height > 0 else { return }
            let animated = animated && !UIAccessibility.isReduceMotionEnabled
            if scale == minimumZoomScale {
                setZoomScale(scale, animated: animated)
            } else {
                let size = CGSize(width: viewport.width / scale, height: viewport.height / scale)
                zoom(
                    to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
                    animated: animated)
            }
            if !animated {
                updateZoomValue()
                onZoom?(scale)
            }
        }

        private func centerPhoto() {
            let top = max(0, (bounds.height - contentSize.height) / 2)
            let left = max(0, (bounds.width - contentSize.width) / 2)
            contentInset = UIEdgeInsets(top: top, left: left, bottom: top, right: left)
        }

        private func updateZoomValue() {
            accessibilityValue = Double(zoomScale).formatted(.percent.precision(.fractionLength(0)))
        }
    }
#endif
