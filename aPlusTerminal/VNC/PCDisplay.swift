#if MESHYY
import SwiftUI
import UIKit

/// Pinch, pan and double-tap only change the local view. The canvas has no
/// reference to a session or any means of sending input to the PC.
struct PCDisplay: UIViewRepresentable {
    let image: CGImage

    func makeUIView(context: Context) -> PCDisplayScrollView { PCDisplayScrollView() }

    func updateUIView(_ view: PCDisplayScrollView, context: Context) {
        view.show(image)
    }

    static func dismantleUIView(_ view: PCDisplayScrollView, coordinator: ()) {
        view.clear()
    }
}

final class PCDisplayScrollView: UIScrollView, UIScrollViewDelegate {
    private let picture = UIImageView()
    private var viewport = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        backgroundColor = .black
        contentInsetAdjustmentBehavior = .never
        isAccessibilityElement = true
        accessibilityIdentifier = "pc.screen"
        accessibilityLabel = "PC screen, view only"
        accessibilityTraits = [.image, .adjustable]
        accessibilityHint = "Adjust to zoom. This only changes the view on this iPhone."
        addSubview(picture)
        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ frame: CGImage) {
        let first = picture.image == nil
        picture.image = UIImage(cgImage: frame)
        if first {
            picture.frame = CGRect(origin: .zero, size: CGSize(width: frame.width, height: frame.height))
            contentSize = picture.bounds.size
            viewport = .zero
            setNeedsLayout()
        }
    }

    func clear() {
        picture.image = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != viewport, bounds.width > 0, bounds.height > 0,
              picture.image != nil else { return }
        viewport = bounds.size
        let fit = min(bounds.width / picture.bounds.width, bounds.height / picture.bounds.height)
        maximumZoomScale = max(1, fit * 5)
        minimumZoomScale = fit
        setZoomScale(fit, animated: false)
        centerPicture()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPicture() }

    private func centerPicture() {
        let x = max(0, (bounds.width - contentSize.width) / 2)
        let y = max(0, (bounds.height - contentSize.height) / 2)
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        accessibilityValue = "\(Int((zoomScale / minimumZoomScale * 100).rounded()))% of fit"
    }

    @objc private func toggleZoom(_ gesture: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        let scale = min(minimumZoomScale * 2, maximumZoomScale)
        let point = gesture.location(in: picture)
        let w = bounds.width / scale
        let h = bounds.height / scale
        zoom(to: CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h), animated: true)
    }

    override func accessibilityIncrement() {
        setZoomScale(min(zoomScale * 2, maximumZoomScale), animated: false)
    }

    override func accessibilityDecrement() {
        setZoomScale(max(zoomScale / 2, minimumZoomScale), animated: false)
    }
}
#endif
