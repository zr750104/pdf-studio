import AppKit
import PDFKit

/// スクリーンショット：ページの範囲を、注釈も含めて画像にしてクリップボードにコピーする（Windows 版 features.js snapshot と同じ考え方）。
/// 解像度は、固定モードなら設定の dpi、そうでなければ今の画面の細かさ（倍率 × 画面の画素密度）。
/// 測定の数値は画面と同じ大きさで写す（文書の中の数値の注釈は画面に出していないので、page.draw では描かれない）
enum Snapshot {
    /// 解像度固定モードで選べる解像度 (dpi)
    static let dpis = [72, 96, 150, 200, 300, 600]
    /// 1 枚の画像の最大画素数（A4 全体の 600 dpi ≒ 3,500 万画素は通る）と、一辺の最大画素数
    static let maxPixels: CGFloat = 64e6
    static let maxSide: CGFloat = 32000

    struct Prefs { var fixed: Bool; var dpi: Int }

    /// 解像度の設定（アプリ全体で 1 つ）
    static var prefs: Prefs {
        get {
            let d = UserDefaults.standard
            let v = d.integer(forKey: "snapshotDPI")
            return Prefs(fixed: d.bool(forKey: "snapshotFixed"), dpi: dpis.contains(v) ? v : 150)
        }
        set {
            UserDefaults.standard.set(newValue.fixed, forKey: "snapshotFixed")
            UserDefaults.standard.set(newValue.dpi, forKey: "snapshotDPI")
        }
    }

    struct Shot { let image: CGImage; let dpi: Int; let reduced: Bool }

    /// page の rect（ページの座標）の範囲を画像にする。dpi は欲しい解像度（大きすぎると下げる）。
    /// labelSize は測定の数値の文字の大きさ（ページの単位。画面と同じにするなら 画面の大きさ ÷ 倍率）
    static func image(page: PDFPage, rect: CGRect, dpi want: CGFloat, labelSize: CGFloat) -> Shot? {
        let box = page.bounds(for: .cropBox)
        // ページの座標 → 表示の座標（回転・切り抜き後。左下が原点）。page.draw(with: .cropBox) もこの座標で描く
        let t = page.transform(for: .cropBox)
        let turned = (page.rotation / 90) % 2 != 0
        let shown = CGRect(origin: .zero, size: turned ? CGSize(width: box.height, height: box.width) : box.size)
        let r = rect.applying(t).standardized.intersection(shown)
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        var k = max(want, 1) / 72
        let limit = min(sqrt(maxPixels / (r.width * r.height)), maxSide / max(r.width, r.height)) * 0.995
        let reduced = k > limit
        if reduced { k = limit }
        let w = max(1, Int((r.width * k).rounded())), h = max(1, Int((r.height * k).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.saveGState()
        ctx.scaleBy(x: k, y: k)
        ctx.translateBy(x: -r.minX, y: -r.minY)
        ctx.interpolationQuality = .high
        page.draw(with: .cropBox, to: ctx)
        ctx.restoreGState()
        // 測定の数値（画面と同じ大きさ）
        let labels = page.annotations.filter(Measure.isLabel)
        if !labels.isEmpty {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            for a in labels {
                let c = CGPoint(x: a.bounds.midX, y: a.bounds.midY).applying(t)
                Measure.drawScreenLabel(a, center: CGPoint(x: (c.x - r.minX) * k, y: (c.y - r.minY) * k), size: labelSize * k)
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        guard let img = ctx.makeImage() else { return nil }
        return Shot(image: img, dpi: Int((k * 72).rounded()), reduced: reduced)
    }

    /// 画像を PNG にしてペーストボードに入れる（自動テストでは名前付きのペーストボードを渡す）
    @discardableResult
    static func copy(_ img: CGImage, to pb: NSPasteboard) -> Bool {
        guard let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { return false }
        pb.clearContents()
        pb.declareTypes([.png], owner: nil)
        return pb.setData(png, forType: .png)
    }
}

extension EditorPDFView {
    /// スクリーンショットの道具でドラッグした範囲をコピーする
    func takeSnapshot(_ rect: CGRect, on page: PDFPage) {
        guard let doc = document else { return }
        guard doc.allowsCopying else {
            Dialog.alert("スクリーンショットを作れません", L("文書の作成者がコピーを許可していません。"), style: .warning)
            return
        }
        let p = Snapshot.prefs
        let k = max(scaleFactor, 0.01)
        let want = p.fixed ? CGFloat(p.dpi) : k * 72 * (window?.backingScaleFactor ?? 2)
        guard let shot = Snapshot.image(page: page, rect: rect, dpi: want, labelSize: Measure.screenLabelSize / k),
              Snapshot.copy(shot.image, to: .general) else {
            Dialog.alert("クリップボードにコピーできませんでした")
            return
        }
        let msg = shot.reduced
            ? "画像が大きすぎるため、解像度を \(shot.dpi) dpi に下げてコピーしました"
            : "画像をコピーしました（\(shot.image.width) × \(shot.image.height) 画素、\(shot.dpi) dpi）"
        Toast.show(L(msg), in: window, seconds: shot.reduced ? 4 : 3)
    }
}
