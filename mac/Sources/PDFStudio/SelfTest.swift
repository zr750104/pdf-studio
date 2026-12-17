import AppKit
import PDFKit

/// `PDFStudio --selftest <出力フォルダ>` で主要機能を UI なしで検証する
enum SelfTest {
    static var failures = 0

    static func check(_ ok: Bool, _ name: String) {
        print(ok ? "✅ \(name)" : "❌ \(name)")
        if !ok { failures += 1 }
    }

    static func run() {
        setbuf(stdout, nil)
        let args = CommandLine.arguments
        let outDir = URL(fileURLWithPath: args.firstIndex(of: "--selftest").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        // テスト中のエラーはユーザーのログに書かない
        ErrorLog.isSelftest = true
        ErrorLog.overrideURL = outDir.appendingPathComponent("errors.log")

        // 一部だけ：PDFSTUDIO_ONLY=snapshot
        if let only = ProcessInfo.processInfo.environment["PDFSTUDIO_ONLY"], only == "snapshot" || only == "split" {
            if only == "split" { splitTests(outDir: outDir) } else { snapshotTests(outDir: outDir) }
            print(failures == 0 ? "\nすべてのテストに合格しました（出力: \(outDir.path)）" : "\n\(failures) 件失敗")
            return
        }

        // 1. テキストから PDF を作成
        let body = (1...3).map { "第\($0)章 PDF Studio のテスト\n" + String(repeating: "これは日本語の本文です。The quick brown fox jumps over the lazy dog. 機密番号 SECRET-\($0)23 を含みます。\n", count: 40) }.joined(separator: "\n")
        let attr = NSAttributedString(string: body, attributes: [.font: NSFont(name: "HiraginoSans-W3", size: 12)!])
        guard let doc = Operations.paginate(attr) else { check(false, "PDF作成"); return }
        check(doc.pageCount >= 3, "テキストから PDF 作成 (\(doc.pageCount) ページ)")
        check((doc.string ?? "").contains("日本語の本文"), "作成した PDF から日本語テキストを抽出")

        // 2. 各種注釈
        let p0 = doc.page(at: 0)!
        let editor = EditorPDFView(frame: NSRect(x: 0, y: 0, width: 800, height: 1000))
        editor.document = doc
        func border(_ w: CGFloat) -> PDFBorder { let b = PDFBorder(); b.lineWidth = w; return b }
        let sq = PDFAnnotation(bounds: CGRect(x: 60, y: 600, width: 150, height: 80), forType: .square, withProperties: nil)
        sq.color = .systemRed; sq.interiorColor = NSColor.systemYellow.withAlphaComponent(0.3); sq.border = border(3)
        p0.addAnnotation(sq)
        let line = PDFAnnotation(bounds: CGRect(x: 240, y: 580, width: 200, height: 120), forType: .line, withProperties: nil)
        line.startPoint = CGPoint(x: 10, y: 10); line.endPoint = CGPoint(x: 190, y: 110); line.endLineStyle = .closedArrow
        line.color = .systemBlue; line.interiorColor = .systemBlue; line.border = border(3)
        p0.addAnnotation(line)
        let ft = PDFAnnotation(bounds: CGRect(x: 60, y: 520, width: 300, height: 40), forType: .freeText, withProperties: nil)
        ft.contents = "テキストボックスの注釈"; ft.font = NSFont(name: "HiraginoSans-W6", size: 18); ft.fontColor = .systemGreen
        ft.color = .clear; ft.border = border(0)
        p0.addAnnotation(ft)
        let ink = PDFAnnotation(bounds: CGRect(x: 380, y: 450, width: 150, height: 100), forType: .ink, withProperties: nil)
        let path = NSBezierPath(); path.move(to: CGPoint(x: 5, y: 5)); path.curve(to: CGPoint(x: 145, y: 95), controlPoint1: CGPoint(x: 140, y: 0), controlPoint2: CGPoint(x: 0, y: 100))
        ink.add(path); ink.color = .purple; ink.border = border(4)
        p0.addAnnotation(ink)
        if let sel = doc.findString("The quick brown fox", withOptions: []).first {
            let b = sel.bounds(for: p0)
            let hl = PDFAnnotation(bounds: b, forType: .highlight, withProperties: nil)
            hl.color = NSColor.systemYellow.withAlphaComponent(0.5)
            hl.quadrilateralPoints = [NSValue(point: NSPoint(x: 0, y: b.height)), NSValue(point: NSPoint(x: b.width, y: b.height)),
                                      NSValue(point: .zero), NSValue(point: NSPoint(x: b.width, y: 0))]
            p0.addAnnotation(hl)
        }
        if let stamp = StampRenderer.make(.approved) {
            p0.addAnnotation(ImageStamp.make(image: stamp, bounds: ImageStamp.rect(for: stamp, centeredAt: CGPoint(x: 470, y: 720), width: 110))!)
        }
        if let hanko = StampRenderer.hanko("山田") {
            p0.addAnnotation(ImageStamp.make(image: hanko, bounds: CGRect(x: 480, y: 600, width: 50, height: 50))!)
        }
        if let dh = StampRenderer.dateHanko(top: "総務部", name: "佐藤") {
            p0.addAnnotation(ImageStamp.make(image: dh, bounds: CGRect(x: 400, y: 600, width: 60, height: 60), opacity: 0.5)!)
        }
        let w = PDFAnnotation(bounds: CGRect(x: 60, y: 460, width: 180, height: 22), forType: .widget, withProperties: nil)
        w.widgetFieldType = .text; w.fieldName = "name"; w.widgetStringValue = "入力値"; w.backgroundColor = NSColor(calibratedRed: 0.88, green: 0.93, blue: 1, alpha: 1)
        p0.addAnnotation(w)

        guard let data = Compositor.serialize(doc), let re = PDFDocument(data: data) else { check(false, "保存"); return }
        let types = Set(re.page(at: 0)!.annotations.compactMap(\.type))
        check(["Square", "Line", "FreeText", "Ink", "Highlight", "Widget"].allSatisfy(types.contains), "注釈の保存と再読み込み \(types.sorted())")
        // 画像・スタンプは焼き込まず、保存後もスタンプ注釈として動かせる（見た目も残る）
        let stamps = re.page(at: 0)!.annotations.filter { ImageStamp.isImageStamp($0) }
        check(stamps.count == 3 && stamps.allSatisfy { $0.type == "Stamp" } && p0.annotations.contains { ImageStamp.isImageStamp($0) && abs(ImageStamp.opacity($0) - 0.5) < 0.01 }, "画像スタンプは保存後も注釈のまま (\(stamps.count) 件)")
        if let st = stamps.first(where: { abs(($0.bounds.midX) - 470) < 1 }) {
            // スタンプの中心あたりに赤い色が描かれている（見た目がある）
            let img = Render.pageAsDisplayed(re.page(at: 0)!, dpi: 72)
            if let rep = img.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)) {
                var red = 0
                let pageH = Int(re.page(at: 0)!.bounds(for: .cropBox).height)
                for x in Int(st.bounds.minX)..<Int(st.bounds.maxX) {
                    for y in Int(st.bounds.minY)..<Int(st.bounds.maxY) where x % 2 == 0 && y % 2 == 0 {
                        if let c = rep.colorAt(x: x, y: pageH - y), c.redComponent > 0.6, c.greenComponent < 0.35 { red += 1 }
                    }
                }
                check(red > 20, "保存したスタンプの見た目が表示される (赤 \(red) 点)")
            }
            // 開き直したあとも、動かして保存できる
            st.bounds = st.bounds.offsetBy(dx: -100, dy: 0)
            let again = re.dataRepresentation().flatMap(PDFDocument.init(data:))
            let moved = again?.page(at: 0)?.annotations.first { ImageStamp.isImageStamp($0) && abs($0.bounds.midX - 370) < 1 }
            check(moved != nil, "開き直したスタンプを動かして保存できる")
        }
        try? data.write(to: outDir.appendingPathComponent("1_annotations.pdf"))
        savePNG(re.page(at: 0)!, outDir.appendingPathComponent("1_annotations.png"))

        // 3. 透かし・ヘッダー/フッター
        Operations.addWatermark(re, pages: Array(0..<re.pageCount), .init())
        Operations.addHeaderFooter(re, pages: Array(0..<re.pageCount), .init(headerLeft: "PDF Studio テスト", headerRight: "{date}"))
        check(re.page(at: 0)!.annotations.contains { $0.type == "FreeText" }, "透かし後も注釈が残る")
        check((re.page(at: 1)!.string ?? "").contains("2 / "), "ページ番号の追加")
        savePNG(re.page(at: 0)!, outDir.appendingPathComponent("2_watermark.png"))

        // 4. 墨消し
        let target = re.findString("SECRET-123", withOptions: [])
        check(!target.isEmpty, "墨消し対象を検索")
        let ocrIndex = target.first?.pages.first.map { re.index(for: $0) } ?? 0
        for s in target { for pg in s.pages { pg.addAnnotation(editor.makeRedactionMark(s.bounds(for: pg))) } }
        let n = Compositor.applyRedactions(re)
        check(n > 0 && !(re.string ?? "").contains("SECRET-123"), "墨消し後に文字が抽出できない")
        savePNG(re.page(at: 0)!, outDir.appendingPathComponent("3_redacted.png"))

        // 5. OCR（墨消しで画像化されたページを認識）
        let before = Operations.pageHasText(re.page(at: ocrIndex)!)
        if let lines = try? Operations.recognize(re.page(at: ocrIndex)!) {
            Operations.applyOCR(re, index: ocrIndex, lines: lines)
            let txt = re.page(at: ocrIndex)!.string ?? ""
            check(!lines.isEmpty && txt.contains("日本語"), "OCR で日本語を認識 (\(lines.count) 行, 認識前テキスト有無=\(before))")
            check(re.findString("quick brown", withOptions: .caseInsensitive).count > 0, "OCR 結果を検索できる")
        } else {
            check(false, "OCR 実行")
        }
        savePNG(re.page(at: ocrIndex)!, outDir.appendingPathComponent("4_ocr.png"))

        // 6. フラット化
        Compositor.flattenInPlace(re)
        check(re.page(at: 0)!.annotations.filter { $0.type != "Link" }.isEmpty, "フラット化で注釈が焼き込まれる")
        savePNG(re.page(at: 0)!, outDir.appendingPathComponent("5_flattened.png"))

        // 7. パスワード保護
        let pwData = Compositor.serialize(re, options: [.userPasswordOption: "pass123", .ownerPasswordOption: "owner456"])
        let locked = pwData.flatMap { PDFDocument(data: $0) }
        check(locked?.isLocked == true, "パスワードで暗号化")
        check(locked?.unlock(withPassword: "pass123") == true, "パスワードで解除")

        // 8. 書き出し
        do {
            try Operations.exportWord(re, to: outDir.appendingPathComponent("6_export.docx"))
            let back = try NSAttributedString(url: outDir.appendingPathComponent("6_export.docx"), options: [:], documentAttributes: nil)
            check(back.string.contains("日本語"), "Word (.docx) 書き出し")
        } catch { check(false, "Word 書き出し: \(error)") }
        let imgs = (try? Operations.exportImages(re, to: outDir, baseName: "7_page", jpeg: true, dpi: 72)) ?? 0
        check(imgs == re.pageCount, "画像書き出し (\(imgs) 枚)")

        // 9. ページ操作・分割・比較・圧縮
        let ex = Operations.extract(re, pages: [2, 0])
        check(ex.pageCount == 2, "ページ抽出")
        let splitDir = outDir.appendingPathComponent("split")
        try? FileManager.default.createDirectory(at: splitDir, withIntermediateDirectories: true)
        check((try? Operations.split(re, groups: [[0], [1, 2]], folder: splitDir, baseName: "s")) == 2, "文書の分割")
        let cmp = Operations.compare(doc, re)
        check(cmp.string.contains(L("ページ 1")), "文書の比較 (\(L("ページ 1")))")
        // 圧縮保存：元より大きくならない（以前は 20 倍に増えていた）
        let plain = Compositor.serialize(re)?.count ?? 0
        let std = Operations.optimize(re, original: plain, strong: false)
        check(std == nil || std!.count < plain, "標準の圧縮で大きくならない (\(plain) → \(std?.count ?? plain) bytes)")
        // スキャン相当の重いページ（細かい画像）は「強力」で小さくなり、ページ数は同じ
        let heavy = PDFDocument()
        for k in 0..<3 {
            let img = NSImage(size: NSSize(width: 1240, height: 1754))
            img.lockFocus()
            for y in stride(from: 0, to: 1754, by: 3) { NSColor(calibratedWhite: CGFloat((y * 7 + k) % 255) / 255, alpha: 1).setFill(); NSRect(x: 0, y: y, width: 1240, height: 3).fill() }
            img.unlockFocus()
            if let p = PDFPage(image: img) { heavy.insert(p, at: heavy.pageCount) }
        }
        let heavySize = Compositor.serialize(heavy)?.count ?? 0
        let strong = Operations.optimize(heavy, original: heavySize, strong: true, dpi: 72, quality: 0.5)
        check(strong != nil && strong!.count < heavySize && PDFDocument(data: strong!)?.pageCount == 3, "強力な圧縮で小さくなる (\(heavySize) → \(strong?.count ?? 0) bytes)")
        let blank = Operations.blankPage()
        check(blank != nil, "空白ページ作成")

        tiffTests(outDir: outDir)
        dropTests(outDir: outDir)
        outlineTests()
        overlayTests(outDir: outDir)
        pageSizeTests(outDir: outDir)
        updateTests()
        uiTextTests(doc: doc, outDir: outDir)
        interactionTests(doc: doc)
        splitTests(outDir: outDir)
        measureTests(outDir: outDir)
        stampTests()
        errorLogTests(outDir: outDir)
        batchTests(outDir: outDir)
        gridTests(doc: doc, outDir: outDir)
        reviewFixTests(outDir: outDir)
        loadedDocTests(outDir: outDir)
        snapshotTests(outDir: outDir)

        if !I18n.missing.isEmpty { print("未翻訳 \(I18n.missing.count) 件: \(I18n.missing.sorted().joined(separator: " / "))") }
        print(failures == 0 ? "\nすべてのテストに合格しました（出力: \(outDir.path)）" : "\n\(failures) 件失敗")
    }

    /// スクリーンショット・測定の数値の大きさ・最初の道具（2.2.0）
    static func snapshotTests(outDir: URL) {
        func gray(_ img: CGImage) -> [UInt8] {
            let w = img.width, h = img.height
            var px = [UInt8](repeating: 255, count: w * h)
            px.withUnsafeMutableBytes { buf in
                let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            return px
        }
        func pdfPage(_ size: CGSize, _ draw: (CGContext) -> Void) -> PDFPage? {
            var box = CGRect(origin: .zero, size: size)
            let data = NSMutableData()
            guard let consumer = CGDataConsumer(data: data as CFMutableData), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
            ctx.beginPage(mediaBox: &box); draw(ctx); ctx.endPage(); ctx.closePDF()
            return PDFDocument(data: data as Data)?.page(at: 0)
        }

        // 最初の道具は手のひら
        check(EditorPDFView(frame: NSRect(x: 0, y: 0, width: 100, height: 100)).tool == .hand, "最初の道具は手のひら")

        // 測定の数値：保存する大きさは用紙に合わせる
        let a4 = CGSize(width: 595.28, height: 841.89), a0 = CGSize(width: 2383.94, height: 3370.39)
        guard let pa4 = pdfPage(a4, { _ in }), let pa0 = pdfPage(a0, { _ in }) else { check(false, "数値：ページの準備"); return }
        let s4 = Measure.outputLabelSize(for: pa4), s0 = Measure.outputLabelSize(for: pa0)
        check(abs(s4 - 10) < 0.01 && abs(s0 - 40) < 0.5, "保存・印刷の数値は用紙に合わせる (A4 \(String(format: "%.1f", s4))、A0 \(String(format: "%.1f", s0)) pt)")
        let mdoc = PDFDocument()
        mdoc.insert(pa0, at: 0)
        let m = Measure.make(kind: "distance", points: [CGPoint(x: 300, y: 2000), CGPoint(x: 1300, y: 2000)], scale: .standard, color: .red, lineWidth: 1,
                             labelSize: Measure.outputLabelSize(for: pa0))
        pa0.addAnnotation(m.shape); pa0.addAnnotation(m.label)
        check(!m.label.shouldDisplay && m.label.bounds.height > 40, "数値の注釈は画面に出さず、保存用の大きさで持つ (高さ \(Int(m.label.bounds.height)))")
        // 隠した数値の描かれ方（PDFKit）：縮小画像（画像の書き出し・強力な最適化）には描かれ、表示（PDFView）には描かれない
        func redIn(_ img: CGImage) -> Int {
            let w = img.width, h = img.height
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return -1 }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let px = ctx.data?.bindMemory(to: UInt8.self, capacity: w * h * 4) else { return -1 }
            var n = 0
            for i in 0..<(w * h) where px[i * 4] > 180 && px[i * 4 + 1] < 90 && px[i * 4 + 2] < 90 { n += 1 }
            return n
        }
        // 線だけのページ（数値の注釈なし）と、隠した数値のあるページ（一度も表示していない）を、別々の文書で比べる
        func probe(withLabel: Bool, shown: Bool = false) -> (thumb: Int, view: Int) {
            guard let pg = pdfPage(a0, { _ in }) else { return (-1, -1) }
            let dd = PDFDocument(); dd.insert(pg, at: 0)
            let mm = Measure.make(kind: "distance", points: [CGPoint(x: 300, y: 2000), CGPoint(x: 1300, y: 2000)], scale: .standard, color: .red, lineWidth: 1, labelSize: 40)
            pg.addAnnotation(mm.shape)
            if withLabel { if shown { mm.label.shouldDisplay = true }; pg.addAnnotation(mm.label) }
            let t = Render.pageAsDisplayed(pg, dpi: 36).cgImage(forProposedRect: nil, context: nil, hints: nil).map(redIn) ?? -1
            let c = CGContext(data: nil, width: Int(a0.width / 2), height: Int(a0.height / 2), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
            c.scaleBy(x: 0.5, y: 0.5)
            let v = PDFView(frame: NSRect(x: 0, y: 0, width: 600, height: 800)); v.document = dd
            v.draw(pg, to: c)
            return (t, c.makeImage().map(redIn) ?? -1)
        }
        let noLabel = probe(withLabel: false), hiddenLabel = probe(withLabel: true)
        let shownLabel = probe(withLabel: true, shown: true)
        // 画像の書き出し・画像化（強力な最適化）では、隠した数値も入る（書き出す間だけ出す）
        if let pg = pdfPage(a0, { _ in }) {
            let dd = PDFDocument(); dd.insert(pg, at: 0)
            let mm = Measure.make(kind: "distance", points: [CGPoint(x: 300, y: 2000), CGPoint(x: 1300, y: 2000)], scale: .standard, color: .red, lineWidth: 1, labelSize: 40)
            pg.addAnnotation(mm.shape); pg.addAnnotation(mm.label)
            let folder = outDir.appendingPathComponent("export-labels")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let n = (try? Operations.exportImages(dd, to: folder, baseName: "m", jpeg: false, dpi: 36)) ?? 0
            let exported = NSImage(contentsOf: folder.appendingPathComponent("m_001.png"))?.cgImage(forProposedRect: nil, context: nil, hints: nil).map(redIn) ?? -1
            let rastered = Operations.rasterize(dd, dpi: 36, quality: 0.9).flatMap(PDFDocument.init(data:))?.page(at: 0)
                .map { Render.pageAsDisplayed($0, dpi: 36) }?.cgImage(forProposedRect: nil, context: nil, hints: nil).map(redIn) ?? -1
            check(n == 1 && exported > 100 && rastered > 100 && !mm.label.shouldDisplay,
                  "画像の書き出し・画像化（強力な最適化）にも測定の数値が入る (赤い画素 書き出し \(exported)、画像化 \(rastered)、画面用は隠したまま)")
        }
        check(hiddenLabel.view == noLabel.view && shownLabel.view > noLabel.view + 100, "隠した数値は、表示（PDFView）には描かれない (隠す \(hiddenLabel.view)、見せる \(shownLabel.view))")

        // 画面：倍率に関係なく同じ見える大きさ
        let ed = EditorPDFView(frame: NSRect(x: 0, y: 0, width: 800, height: 800))
        ed.document = mdoc
        ed.autoScales = false
        var heights: [Int] = []
        for z: CGFloat in [0.25, 1, 3] { ed.scaleFactor = z; heights.append(Int((ed.screenLabelRect(m.label).height * ed.scaleFactor).rounded())) }
        check(heights.max()! - heights.min()! <= 1 && heights[0] >= 14 && heights[0] <= 20, "画面の数値は倍率を変えても同じ大きさ (高さ \(heights.map(String.init).joined(separator: ", ")) ポイント、倍率 0.25 / 1 / 3)")
        // 保存すると数値は見える状態で入り、画面用の文書は隠したまま
        if let data = Compositor.serialize(mdoc), let re = PDFDocument(data: data), let rl = re.page(at: 0)?.annotations.first(where: Measure.isLabel) {
            check(rl.shouldDisplay && abs(rl.bounds.height - m.label.bounds.height) < 1 && !m.label.shouldDisplay,
                  "保存した PDF では数値が見え、大きさも残る (高さ \(Int(rl.bounds.height))、画面用は隠したまま \(!m.label.shouldDisplay))")
            // 読み込んだ測定を直すと、用紙に合わせた大きさで作り直す（PDFKit は読み込んだ大きさを 12 と読むため）
            if let rs = re.page(at: 0)?.annotations.first(where: { Measure.data(of: $0) != nil }), let d = Measure.data(of: rs) {
                Measure.apply(kind: d.kind, points: Measure.absolute(d, origin: rs.bounds.origin), scale: d.scale, shape: rs, label: rl)
                check(abs((rl.font?.pointSize ?? 0) - s0) < 0.5, "読み込んだ測定を直すと、数値は用紙に合わせた大きさ (\(String(format: "%.1f", rl.font?.pointSize ?? 0)) pt)")
                // 保存し直して読み直しても、数値の見た目（範囲の高さ）は用紙に合わせた大きさ
                let h2 = Compositor.serialize(re).flatMap(PDFDocument.init(data:))?.page(at: 0)?.annotations.first(where: Measure.isLabel)?.bounds.height ?? 0
                check(h2 > s0, "直した測定を保存し直しても、数値は用紙に合わせた大きさで残る (高さ \(Int(h2)))")
            }
        } else { check(false, "数値：保存して読み直す") }
        // 文書を開くと、数値は画面に出さない設定になる
        if let data = Compositor.serialize(mdoc), let re = PDFDocument(data: data) {
            let sd = PDFStudioDocument()
            sd.setInitialPDF(re)
            check(re.page(at: 0)?.annotations.filter(Measure.isLabel).allSatisfy { !$0.shouldDisplay } == true, "開いた文書の数値は、画面には重ねて描く（注釈は隠す）")
        }

        // スクリーンショット：回転・トリミングしたページで、全体を描いて切り抜いた画像と一致する
        guard let sp = pdfPage(CGSize(width: 500, height: 400), { ctx in
            ctx.setFillColor(NSColor(red: 0, green: 0.6, blue: 0, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 60, y: 60, width: 200, height: 100))
            ctx.setStrokeColor(NSColor.black.cgColor)
            for k in 0..<12 { ctx.setLineWidth(CGFloat(1 + k % 3)); ctx.move(to: CGPoint(x: 30 + k * 35, y: 30)); ctx.addLine(to: CGPoint(x: 50 + k * 30, y: 370)); ctx.strokePath() }
        }) else { check(false, "スクリーンショット：ページの準備"); return }
        sp.setBounds(CGRect(x: 20, y: 20, width: 420, height: 340), for: .cropBox)
        sp.rotation = 90
        let sq = PDFAnnotation(bounds: CGRect(x: 150, y: 150, width: 140, height: 90), forType: .square, withProperties: nil)
        sq.color = .red
        let sb = PDFBorder(); sb.lineWidth = 5; sq.border = sb
        sp.addAnnotation(sq)
        let rect = CGRect(x: 40, y: 40, width: 360, height: 280)
        let k: CGFloat = 150 / 72
        if let shot = Snapshot.image(page: sp, rect: rect, dpi: 150, labelSize: 12) {
            check(abs(CGFloat(shot.image.width) - 280 * k) <= 1 && abs(CGFloat(shot.image.height) - 360 * k) <= 1 && shot.dpi == 150,
                  "スクリーンショット：解像度固定 150 dpi の大きさ (\(shot.image.width)×\(shot.image.height)、回転で縦横が入れ替わる)")
            // 全体を同じ倍率で描いて、同じ範囲を切り抜く
            let box = sp.bounds(for: .cropBox)
            let fw = Int((box.height * k).rounded()), fh = Int((box.width * k).rounded())
            let full = CGContext(data: nil, width: fw, height: fh, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            full.setFillColor(CGColor(gray: 1, alpha: 1)); full.fill(CGRect(x: 0, y: 0, width: fw, height: fh))
            full.scaleBy(x: k, y: k); sp.draw(with: .cropBox, to: full)
            let r = rect.applying(sp.transform(for: .cropBox)).standardized
            // CGImage の切り抜きは上の行から数える
            let crop = CGRect(x: (r.minX * k).rounded(), y: (CGFloat(fh) - r.maxY * k).rounded(), width: CGFloat(shot.image.width), height: CGFloat(shot.image.height))
            if let ref = full.makeImage()?.cropping(to: crop) {
                let a = gray(shot.image), b = gray(ref)
                var diff = 0, bad = 0
                for i in 0..<min(a.count, b.count) { let d = abs(Int(a[i]) - Int(b[i])); diff += d; if d > 100 { bad += 1 } }
                let mean = Double(diff) / Double(a.count)
                check(a.count == b.count && mean < 4 && Double(bad) / Double(a.count) < 0.01,
                      "スクリーンショット：回転・トリミングしたページでも、全体を描いて切り抜いた画像と一致（注釈も写る） (平均差 \(String(format: "%.2f", mean))、大きな差 \(String(format: "%.2f", Double(bad) * 100 / Double(a.count)))%)")
            } else { check(false, "スクリーンショット：比べる画像") }
            // ペーストボードにコピーできる（自動テストでは名前付きのペーストボードを使い、ふだんのクリップボードに触れない）
            let pb = NSPasteboard(name: NSPasteboard.Name("PDFStudio-selftest"))
            let ok = Snapshot.copy(shot.image, to: pb)
            let back = pb.data(forType: .png).flatMap(NSBitmapImageRep.init(data:))
            check(ok && back?.pixelsWide == shot.image.width && back?.pixelsHigh == shot.image.height, "スクリーンショット：PNG でコピーされる (\(back?.pixelsWide ?? 0)×\(back?.pixelsHigh ?? 0))")
            pb.releaseGlobally()
        } else { check(false, "スクリーンショット：画像を作る") }
        // 測定の数値は画面と同じ大きさで写る（隠した注釈の代わりに描く）
        if let shot = Snapshot.image(page: pa0, rect: CGRect(x: 600, y: 1900, width: 400, height: 200), dpi: 72, labelSize: 30) {
            let px = shot.image.dataProvider?.data.flatMap { CFDataGetBytePtr($0) }
            var red = 0
            if let px { let bpr = shot.image.bytesPerRow; for y in 0..<shot.image.height { for x in 0..<shot.image.width { let o = y * bpr + x * 4; if px[o] > 180 && px[o + 1] < 90 { red += 1 } } } }
            check(red > 50, "スクリーンショット：測定の数値も写る (赤い画素 \(red))")
        }
        // ページの外まで囲んでも、ページの中に収める
        if let shot = Snapshot.image(page: pa4, rect: CGRect(x: -100, y: -100, width: 300, height: 250), dpi: 72, labelSize: 12) {
            check(shot.image.width == 200 && shot.image.height == 150, "スクリーンショット：ページの外はページの中に収める (\(shot.image.width)×\(shot.image.height))")
        }
        // 大きすぎるときは解像度を下げる（A0 全体の 600 dpi）。A4 全体の 600 dpi は下げない
        if let big = Snapshot.image(page: pa0, rect: CGRect(origin: .zero, size: a0), dpi: 600, labelSize: 12),
           let s4 = Snapshot.image(page: pa4, rect: CGRect(origin: .zero, size: a4), dpi: 600, labelSize: 12) {
            check(big.reduced && big.dpi < 600 && CGFloat(big.image.width * big.image.height) <= Snapshot.maxPixels && !s4.reduced && s4.dpi == 600,
                  "スクリーンショット：大きすぎるときだけ解像度を下げる (A0 \(big.dpi) dpi、A4 \(s4.dpi) dpi)")
        }
        // 大きなスキャン図面（2.8 億画素の白黒画像だけのページ）でも、範囲だけなら速く作れる
        let W = 20000, H = 14000, row = W / 8
        var raw = [UInt8](repeating: 0xff, count: row * H)
        for y in stride(from: 0, to: H, by: 200) { for yy in y..<min(H, y + 4) { for x in 0..<row { raw[yy * row + x] = 0 } } }
        let provider = CGDataProvider(data: Data(raw) as CFData)!
        if let img = CGImage(width: W, height: H, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: row, space: CGColorSpaceCreateDeviceGray(),
                             bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
           let scan = pdfPage(CGSize(width: 2000, height: 1400), { $0.draw(img, in: CGRect(x: 0, y: 0, width: 2000, height: 1400)) }) {
            var times: [String] = []
            var dark = true
            for dpi: CGFloat in [300, 600] {
                let t0 = Date()
                let shot = Snapshot.image(page: scan, rect: CGRect(x: 500, y: 500, width: 300, height: 200), dpi: dpi, labelSize: 12)
                times.append("\(Int(dpi)) dpi \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
                if let shot { let g = gray(shot.image); if g.filter({ $0 < 100 }).count < 500 { dark = false } } else { dark = false }
            }
            check(dark, "スクリーンショット：大きなスキャン図面でも範囲を作れる (\(times.joined(separator: " / ")))")
        }
    }

    /// 新しい版を探す（配布ページの一覧から Mac 版の zip を選ぶ。Windows 版のファイルは見ない）
    static func updateTests() {
        let json = """
        [{"draft":false,"prerelease":false,"html_url":"https://github.com/zr750104/pdf-studio/releases/tag/v1.5.19","assets":[{"name":"PDF-Studio-Setup-1.5.19.exe"},{"name":"latest.yml"},{"name":"PDF-Studio-Mac-2.1.0.zip"}]},
         {"draft":false,"prerelease":false,"html_url":"https://example/old","assets":[{"name":"PDF-Studio-Mac-2.0.0.zip"}]},
         {"draft":true,"prerelease":false,"html_url":"https://example/draft","assets":[{"name":"PDF-Studio-Mac-9.0.0.zip"}]}]
        """
        let f = UpdateCheck.newestMac(in: Data(json.utf8))
        check(f?.version == "2.1.0" && f?.page.absoluteString.hasSuffix("v1.5.19") == true, "新しい Mac 版を見つける (\(f?.version ?? "なし"))")
        check(UpdateCheck.isNewer("2.0.10", than: "2.0.9") && !UpdateCheck.isNewer("2.0.0", than: "2.0") && !UpdateCheck.isNewer("1.9", than: "2.0.0"), "版の比較")
        check(UpdateCheck.newestMac(in: Data("[{\"assets\":[{\"name\":\"PDF-Studio-Setup-1.5.18.exe\"}]}]".utf8)) == nil, "Mac 版がなければお知らせしない")
    }

    /// 試験用ファイルの場所（ソースの test/fixtures）
    static var fixtures: URL {
        if let d = ProcessInfo.processInfo.environment["PDFSTUDIO_FIXTURES"] { return URL(fileURLWithPath: d) }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("test/fixtures")
    }

    /// 画像を灰色の画素の配列にする（比較用）
    static func grayPixels(_ img: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
        var buf = [UInt8](repeating: 255, count: w * h)
        buf.withUnsafeMutableBytes { p in
            let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.interpolationQuality = .none
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return buf
    }

    /// TIFF を開く（G4 はそのまま埋め込み、ほかは圧縮し直す）。画素が ImageIO で読んだものと同じか
    static func tiffTests(outDir: URL) {
        let fm = FileManager.default
        var files = ["multipage.tif", "fax_g4.tif"]
        files += ((try? fm.contentsOfDirectory(atPath: fixtures.appendingPathComponent("tiffvar").path)) ?? []).filter { $0.hasSuffix(".tif") }.sorted().map { "tiffvar/" + $0 }
        for f in files {
            let url = fixtures.appendingPathComponent(f)
            guard let data = try? Data(contentsOf: url), let src = CGImageSourceCreateWithData(data as CFData, nil) else { check(false, "TIFF を読む \(f)"); continue }
            guard let pdfData = try? TiffImport.pdfData(from: data), let pdf = PDFDocument(data: pdfData) else { check(false, "TIFF を PDF にする \(f)"); continue }
            let n = CGImageSourceGetCount(src)
            var worst = 0.0
            for i in 0..<min(n, pdf.pageCount) {
                guard let ref = CGImageSourceCreateImageAtIndex(src, i, nil), let page = pdf.page(at: i) else { continue }
                let w = min(600, ref.width), h = max(1, ref.height * w / max(1, ref.width))
                let thumb = page.thumbnail(of: NSSize(width: w, height: h), for: .mediaBox)
                guard let mine = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
                let a = grayPixels(ref, w, h), b = grayPixels(mine, w, h)
                // 平均の明るさの差（0〜255）。JPEG にしたページは少し違ってよい
                let diff = zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count)
                worst = max(worst, diff)
            }
            let s = TiffImport.lastStats
            check(pdf.pageCount == n && worst < 12, "TIFF の画素が元と同じ \(f) (\(pdf.pageCount)/\(n) ページ, 差 \(String(format: "%.1f", worst)), そのまま \(s.passthrough)・G4 \(s.reencodedG4)・JPEG \(s.jpeg))")
        }
        // G4 の FAX はそのまま埋め込む（展開しない）
        if let data = try? Data(contentsOf: fixtures.appendingPathComponent("fax_g4.tif")), (try? TiffImport.pdfData(from: data)) != nil {
            let s = TiffImport.lastStats
            check(s.jpeg == 0 && s.passthrough + s.reencodedG4 == s.pages, "白黒の TIFF は白黒のまま（G4）入れる (そのまま \(s.passthrough)・G4 \(s.reencodedG4) / \(s.pages))")
        }
        // TIFF を開いただけなら変更ありにしない（閉じるときに確かめない）。編集したら変更ありになる。ほかの新しい文書は変更あり
        do {
            let t = PDFStudioDocument.makeNew(PDFDocument(), title: "view.pdf", edited: false)
            let viewOnly = !t.isDocumentEdited
            t.updateChangeCount(.changeDone)
            let made = PDFStudioDocument.makeNew(PDFDocument(), title: "made.pdf")
            check(viewOnly && t.isDocumentEdited && made.isDocumentEdited, "TIFF を開いただけなら閉じるときに確かめない（編集したら確かめる、作った文書は確かめる）")
        }
        // 大きな TIFF（ユーザーと同じ 256 ページの白黒スキャン）の速さ。PDFSTUDIO_BENCH_TIFF で指定したときだけ
        if let bench = ProcessInfo.processInfo.environment["PDFSTUDIO_BENCH_TIFF"], let data = try? Data(contentsOf: URL(fileURLWithPath: bench), options: .mappedIfSafe) {
            let t = Date()
            let pdfData = try? TiffImport.pdfData(from: data)
            let conv = Date().timeIntervalSince(t)
            let t2 = Date()
            let pdf = pdfData.flatMap { PDFDocument(data: $0) }
            let p0 = pdf?.page(at: 0)?.thumbnail(of: NSSize(width: 1200, height: 1700), for: .mediaBox)
            let first = Date().timeIntervalSince(t2)
            let t3 = Date()
            _ = pdf?.page(at: 200)?.thumbnail(of: NSSize(width: 1200, height: 1700), for: .mediaBox)
            check(pdf != nil && p0 != nil && conv + first < 5, "256 ページの TIFF を速く開く (変換 \(String(format: "%.2f", conv)) 秒・最初のページ \(String(format: "%.2f", first)) 秒・201 ページ目 \(String(format: "%.2f", Date().timeIntervalSince(t3))) 秒, \(pdf?.pageCount ?? 0) ページ, \((pdfData?.count ?? 0) / 1_000_000) MB, そのまま \(TiffImport.lastStats.passthrough))")
        }
    }

    /// ドロップ：PDF・TIFF は開く、画像・Word・テキストは 1 ファイルずつ PDF にする、ほかは名前を出して知らせる
    static func dropTests(outDir: URL) {
        let dir = outDir.appendingPathComponent("drop")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let img = NSImage(size: NSSize(width: 200, height: 100), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
        let png = dir.appendingPathComponent("画像.png")
        if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) { try? rep.representation(using: .png, properties: [:])?.write(to: png) }
        let sjis = dir.appendingPathComponent("メモ.txt")
        try? "シフトJISの本文です。".data(using: .shiftJIS)?.write(to: sjis)
        let html = dir.appendingPathComponent("page.html")
        try? "<html><body><h1>見出し</h1><p>本文</p></body></html>".data(using: .utf8)?.write(to: html)
        let json = dir.appendingPathComponent("data.json")
        try? "{\"a\": 1}".data(using: .utf8)?.write(to: json)
        let brokenPng = dir.appendingPathComponent("壊れた.png")
        try? Data([1, 2, 3]).write(to: brokenPng)
        let urls = [png, sjis, html, json, brokenPng, dir.appendingPathComponent("a.pdf"), dir.appendingPathComponent("b.TIF")]
        let r = DropOpen.prepare(urls)
        check(r.open.map(\.lastPathComponent) == ["a.pdf", "b.TIF"], "ドロップ：PDF と TIFF はそのまま開く (\(r.open.map(\.lastPathComponent)))")
        check(r.made.map(\.1) == ["画像.pdf", "メモ.pdf", "page.pdf"] && r.made.allSatisfy { $0.0.pageCount >= 1 },
              "ドロップ：画像・テキスト・HTML は 1 ファイルずつ PDF にする (\(r.made.map { "\($0.1)=\($0.0.pageCount)" }))")
        check((r.made.dropFirst().first?.0.string ?? "").contains("シフトJISの本文"), "ドロップ：Shift_JIS のテキストを読める")
        check(r.skipped.count == 2 && r.skipped[0].hasPrefix("data.json") && r.skipped[1].hasPrefix("壊れた.png"),
              "ドロップ：開けないファイルは名前を出して知らせる (\(r.skipped))")
    }

    /// しおりの編集：並べ替え・段の上げ下げ・名前の変更・削除。どれも元に戻せ、保存して開き直しても形が残る
    static func outlineTests() {
        let doc = PDFDocument()
        for i in 0..<3 { if let p = Operations.blankPage() { doc.insert(p, at: i) } }
        let root = PDFOutline()
        doc.outlineRoot = root
        var marks: [PDFOutline] = []
        for (i, name) in ["A", "B", "C"].enumerated() {
            let o = PDFOutline()
            o.label = name
            o.destination = PDFDestination(page: doc.page(at: i)!, at: CGPoint(x: 0, y: 800))
            root.insertChild(o, at: i)
            marks.append(o)
        }
        _ = marks
        // ファイルから開いたときと同じく、書き出して読み込んだ文書で試す（PDFKit は読み込んだ文書のしおりの変更を保存に反映しない）
        guard let loaded = doc.dataRepresentation().flatMap(PDFDocument.init(data:)), let lr = loaded.outlineRoot, lr.numberOfChildren == 3,
              let a = lr.child(at: 0), let b = lr.child(at: 1), let c = lr.child(at: 2) else { check(false, "しおり：読み込んだ文書の準備"); return }
        let d = PDFStudioDocument.makeNew(loaded, title: "outline.pdf", edited: false)
        guard let um = d.undoManager else { check(false, "しおり：取り消しの準備"); return }
        um.groupsByEvent = false
        func step(_ body: () -> Void) { um.beginUndoGrouping(); body(); um.endUndoGrouping() }
        func shape(_ o: PDFOutline? = nil) -> String {
            let n = o ?? d.pdf.outlineRoot!
            return (0..<n.numberOfChildren).map { i -> String in
                let x = n.child(at: i)!
                return (x.label ?? "?") + (x.numberOfChildren > 0 ? "(" + shape(x) + ")" : "")
            }.joined(separator: ",")
        }
        var ok = true
        var log: [String] = []
        func expect(_ s: String) { log.append(shape()); if shape() != s { ok = false } }
        step { OutlineEdit.move(c, by: -1, in: d) }; expect("A,C,B")
        let edited = d.isDocumentEdited
        step { OutlineEdit.indent(c, in: d) }; expect("A(C),B")
        let topCantMove = !OutlineEdit.move(a, by: -1, in: d) && !OutlineEdit.indent(a, in: d) && !OutlineEdit.outdent(a, in: d)
        step { OutlineEdit.outdent(c, in: d) }; expect("A,C,B")
        step { OutlineEdit.indent(b, in: d) }; expect("A,C(B)")
        step { OutlineEdit.rename(b, to: "B2", in: d) }; expect("A,C(B2)")
        step { OutlineEdit.remove(a, in: d) }; expect("C(B2)")
        // 保存して開き直す
        let saved = Compositor.serialize(d.pdf).flatMap(PDFDocument.init(data:))
        let reopened = saved.map { s in PDFStudioDocument.makeNew(s, title: "re.pdf", edited: false) }
        var savedShape = ""
        if let r = reopened?.pdf.outlineRoot {
            savedShape = (0..<r.numberOfChildren).map { r.child(at: $0)!.label ?? "?" }.joined(separator: ",") + "/" + (r.child(at: 0)?.child(at: 0)?.label ?? "-")
        }
        let destOk = (saved?.outlineRoot?.child(at: 0)?.child(at: 0)?.destination?.page).map { saved!.index(for: $0) } == 1
        for _ in 0..<6 { um.undo() }
        log.append(shape())
        let undone = shape() == "A,B,C"
        um.redo(); um.redo()
        let redone = shape() == "A(C),B"
        // ページの操作（文書が入れ替わる）を取り消したあとも、しおりの取り消しが効く
        step { OutlineEdit.move(b, by: 1, in: d) }   // A(C),B → A(C),B は端なので動かない
        step { _ = OutlineEdit.outdent(c, in: d) }; let beforeStruct = shape()   // A,C,B
        step { d.performStructuralChange("ページの回転") { pdf in pdf.page(at: 0)?.rotation = 90 } }
        um.undo()   // ページの回転を取り消す（文書が入れ替わる）
        let replaced = shape() == beforeStruct
        um.undo()   // しおりの「1 段上げる」を取り消す
        let afterReplace = shape() == "A(C),B"
        // 削除 → ページの操作 → 取り消し 2 回：戻ったしおりは今の文書のページを指す
        // 文書が入れ替わったので、今の文書のしおり（A の子の C）を使う（画面も今の文書のしおりを渡す）
        var trace = [shape()]
        if let cNow = d.pdf.outlineRoot?.child(at: 0)?.child(at: 0) { step { OutlineEdit.remove(cNow, in: d) } }
        trace.append(shape())
        step { d.performStructuralChange("ページの回転") { pdf in pdf.page(at: 0)?.rotation = 180 } }
        trace.append(shape())
        um.undo(); trace.append(shape())
        um.undo(); trace.append(shape())
        let back = d.pdf.outlineRoot?.child(at: 0)?.child(at: 0)
        let backPage = back?.destination?.page.map { d.pdf.index(for: $0) }
        let restoredOk = shape() == "A(C),B" && backPage == 2
        check(replaced && afterReplace && restoredOk, "しおり：ページの操作を取り消したあとも、しおりの取り消しが効く（削除したしおりは今の文書のページを指す \(String(describing: backPage))） (\(beforeStruct) → \(trace.joined(separator: " → ")))")
        check(ok && edited && topCantMove && undone && redone && savedShape == "C/B2" && destOk,
              "しおり：並べ替え・段の上げ下げ・名前の変更・削除を元に戻せ、保存しても形が残る (\(log.joined(separator: " → ")), やり直し \(shape()), 保存後 \(savedShape), 移動先 \(destOk))")
    }

    /// 重ねて比較（Windows 版と同じ図面）：右に 6pt・上に 4pt ずれた版に 1 本足したものを比べる
    static func overlayTests(outDir: URL) {
        func drawing(_ shift: CGPoint, extra: Bool) -> PDFDocument? {
            let data = NSMutableData()
            var box = CGRect(x: 0, y: 0, width: 842, height: 595)   // A4 横
            guard let consumer = CGDataConsumer(data: data as CFMutableData), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
            ctx.beginPDFPage(nil)
            func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ w: CGFloat = 1.2) {
                ctx.setLineWidth(w)
                ctx.move(to: CGPoint(x: x1 + shift.x, y: y1 + shift.y)); ctx.addLine(to: CGPoint(x: x2 + shift.x, y: y2 + shift.y)); ctx.strokePath()
            }
            line(40, 40, 800, 40); line(800, 40, 800, 555); line(800, 555, 40, 555); line(40, 555, 40, 40)   // 枠
            for k in 0..<12 { line(80 + CGFloat(k) * 55, 80, 120 + CGFloat(k) * 55, 300 + CGFloat(k % 3) * 60, 0.8) }   // 図
            line(100, 420, 500, 420, 2); line(300, 330, 300, 520, 2)
            if extra { line(560, 120, 760, 260, 1.5) }   // 新しい版で足した線
            ctx.endPDFPage(); ctx.closePDF()
            return PDFDocument(data: data as Data)
        }
        guard let old = drawing(.zero, extra: false), let new = drawing(CGPoint(x: 6, y: 4), extra: true),
              let pa = old.page(at: 0), let pb = new.page(at: 0) else { check(false, "重ねて比較：図面を作る"); return }
        let t0 = Date()
        guard let r = Overlay.overlay(pa, pb) else { check(false, "重ねて比較：重ねる"); return }
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        let s = 200.0 / 72
        let okShift = abs(Double(r.shiftPx.0) + 6 * s) <= 2 && abs(Double(r.shiftPx.1) - 4 * s) <= 2
        check(okShift, "重ねて比較：ずれを見つけて合わせる (\(r.shiftPx.0), \(r.shiftPx.1) 画素 / 期待 \(String(format: "%.1f", -6 * s)), \(String(format: "%.1f", 4 * s)) → \(r.shiftMm.0), \(r.shiftMm.1) mm)")
        check(r.added > 300 && Double(r.removed) < Double(r.added) * 0.1 && r.changed,
              "重ねて比較：足した線だけが新しい版だけの線になる（縁は色づかない） (新 \(r.added) / 旧 \(r.removed) / 線全体 \(r.total), \(ms)ms)")
        if let same = Overlay.overlay(pa, pa) {
            check(same.added + same.removed == 0 && same.shiftPx == (0, 0) && !same.changed, "重ねて比較：同じ図面同士は違いなし (\(same.added + same.removed))")
        } else { check(false, "重ねて比較：同じ図面同士") }
        // 文書どうし：結果は古い版のページの大きさで、ページ数は少ない方まで
        let longer = PDFDocument(data: new.dataRepresentation()!)!
        if let p = Operations.blankPage() { longer.insert(p, at: 1) }
        let c = Overlay.compare(old, longer, progress: { _, _ in }, cancelled: { false })
        let pageOk = c.map { $0.doc.pageCount == 1 && $0.changed == 1 && $0.doc.page(at: 0)!.bounds(for: .mediaBox).size == CGSize(width: 842, height: 595) } ?? false
        check(pageOk && c?.notes.count == 1, "重ねて比較：結果の PDF を作り、ページ数の違いを知らせる (\(c?.doc.pageCount ?? -1) ページ, 違い \(c?.changed ?? -1), \(c?.notes ?? []))")
        if let png = c?.doc.page(at: 0)?.thumbnail(of: NSSize(width: 1200, height: 850), for: .mediaBox).tiffRepresentation {
            try? NSBitmapImageRep(data: png)?.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("overlay-result.png"))
        }
        check(Overlay.compare(old, new, progress: { _, _ in }, cancelled: { true }) == nil, "重ねて比較：中止できる")
    }

    /// ページの大きさをそろえる：注釈の全種類・リンク・しおり・回転・切り抜きのずれ。そろえる → 保存 → 開き直して位置を比べる
    static func pageSizeTests(outDir: URL) {
        let letter = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = NSMutableData()
        var box = letter
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { check(false, "大きさ：準備"); return }
        for _ in 0..<3 {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(gray: 0, alpha: 1)
            ctx.fill(CGRect(x: 100, y: 100, width: 50, height: 50))   // 位置を確かめる黒い四角
            ctx.endPDFPage()
        }
        ctx.closePDF()
        guard let doc = PDFDocument(data: data as Data), doc.pageCount == 3, let p0 = doc.page(at: 0), let p1 = doc.page(at: 1), let p2 = doc.page(at: 2) else { check(false, "大きさ：準備"); return }
        p1.rotation = 90
        p2.setBounds(CGRect(x: 20, y: 30, width: 560, height: 700), for: .cropBox)
        func border(_ w: CGFloat) -> PDFBorder { let b = PDFBorder(); b.lineWidth = w; return b }
        let sq = PDFAnnotation(bounds: CGRect(x: 300, y: 600, width: 100, height: 50), forType: .square, withProperties: nil)
        sq.color = .red; sq.border = border(3); p0.addAnnotation(sq)
        let line = PDFAnnotation(bounds: CGRect(x: 200, y: 300, width: 200, height: 120), forType: .line, withProperties: nil)
        line.startPoint = CGPoint(x: 10, y: 10); line.endPoint = CGPoint(x: 190, y: 110); line.color = .blue; line.border = border(2); p0.addAnnotation(line)
        let ft = PDFAnnotation(bounds: CGRect(x: 60, y: 520, width: 300, height: 40), forType: .freeText, withProperties: nil)
        ft.contents = "テキストボックス"; ft.font = NSFont(name: "HiraginoSans-W3", size: 18); ft.color = .clear; ft.border = border(0); p0.addAnnotation(ft)
        let ink = PDFAnnotation(bounds: CGRect(x: 380, y: 450, width: 150, height: 100), forType: .ink, withProperties: nil)
        let path = NSBezierPath(); path.move(to: CGPoint(x: 5, y: 5)); path.line(to: CGPoint(x: 145, y: 95)); ink.add(path); ink.color = .purple; ink.border = border(4); p0.addAnnotation(ink)
        let hl = PDFAnnotation(bounds: CGRect(x: 100, y: 250, width: 120, height: 14), forType: .highlight, withProperties: nil)
        hl.quadrilateralPoints = [NSValue(point: NSPoint(x: 0, y: 14)), NSValue(point: NSPoint(x: 120, y: 14)), NSValue(point: .zero), NSValue(point: NSPoint(x: 120, y: 0))]
        hl.color = NSColor.systemYellow.withAlphaComponent(0.5); p0.addAnnotation(hl)
        let stampRect = CGRect(x: 420, y: 150, width: 120, height: 60)
        if let img = StampRenderer.make(.approved), let st = ImageStamp.make(image: img, bounds: stampRect) { p0.addAnnotation(st) }
        let scale100 = MeasureScale(factor: MeasureScale.factor(ratio: 100, unit: "mm"), unit: "mm", label: "1:100", ratio: 100, decimals: 1)
        let m = Measure.make(kind: "distance", points: [CGPoint(x: 100, y: 700), CGPoint(x: 400, y: 700)], scale: scale100, color: .red, lineWidth: 1)
        p0.addAnnotation(m.shape); p0.addAnnotation(m.label)
        let labelBefore = m.label.contents ?? ""
        let link = PDFAnnotation(bounds: CGRect(x: 50, y: 50, width: 100, height: 20), forType: .link, withProperties: nil)
        link.destination = PDFDestination(page: p2, at: CGPoint(x: 100, y: 500)); p0.addAnnotation(link)
        let root = PDFOutline(); doc.outlineRoot = root
        let ol = PDFOutline(); ol.label = "3 ページ"; ol.destination = PDFDestination(page: p2, at: CGPoint(x: 120, y: 600)); root.insertChild(ol, at: 0)

        // ファイルを開いてからそろえるのと同じく、保存して読み込んだ文書で試す
        guard let fileDoc = Compositor.serialize(doc).flatMap(PDFDocument.init(data:)), fileDoc.pageCount == 3,
              let f0 = fileDoc.page(at: 0), let f2 = fileDoc.page(at: 2) else { check(false, "大きさ：読み込んだ文書の準備"); return }
        let a4 = PageSize.papers[1].size
        guard let t0 = PageSize.plan(f0, paper: a4, onlyShrink: false), let t2 = PageSize.plan(f2, paper: a4, onlyShrink: false) else { check(false, "大きさ：計画"); return }
        let s = t0.scale
        let r = PageSize.normalize(fileDoc, pages: [0, 1, 2], paper: a4, onlyShrink: false)
        func near(_ a: CGFloat, _ b: CGFloat, _ tol: CGFloat = 1.5) -> Bool { abs(a - b) <= tol }
        func nearRect(_ a: CGRect, _ b: CGRect) -> Bool { near(a.minX, b.minX) && near(a.minY, b.minY) && near(a.width, b.width) && near(a.height, b.height) }
        func nearPt(_ a: CGPoint, _ b: CGPoint) -> Bool { near(a.x, b.x) && near(a.y, b.y) }
        /// 黒い四角の中心が暗いか（回転なしのページ）
        func dark(_ page: PDFPage, at p: CGPoint) -> Bool {
            let size = page.bounds(for: .mediaBox).size
            guard let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: Int(size.width),
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(origin: .zero, size: size))
            page.draw(with: .mediaBox, to: c)
            guard let d = c.data?.bindMemory(to: UInt8.self, capacity: Int(size.width) * Int(size.height)) else { return false }
            let x = Int(p.x), y = Int(size.height) - 1 - Int(p.y)
            return d[y * Int(size.width) + x] < 128
        }
        // 保存して開き直す
        let saved = Compositor.serialize(fileDoc).flatMap(PDFDocument.init(data:))
        for (label, d) in [("そろえた直後", fileDoc), ("保存して開き直したあと", saved)] {
            guard let d, d.pageCount == 3, let q0 = d.page(at: 0), let q1 = d.page(at: 1), let q2 = d.page(at: 2) else { check(false, "大きさ：\(label)の文書"); continue }
            var bad: [String] = []
            let m0 = q0.bounds(for: .mediaBox).size, m1 = q1.bounds(for: .mediaBox).size, m2 = q2.bounds(for: .cropBox)
            if !(near(m0.width, a4.width, 0.5) && near(m0.height, a4.height, 0.5)) { bad.append("1 ページの大きさ \(m0)") }
            if !(q1.rotation == 90 && near(m1.width, a4.width, 0.5) && near(m1.height, a4.height, 0.5)) { bad.append("回転したページ \(q1.rotation) \(m1)") }
            if !(near(m2.width, a4.width, 0.5) && near(m2.height, a4.height, 0.5)) { bad.append("切り抜きのずれたページ \(m2)") }
            if !dark(q0, at: CGPoint(x: 125, y: 125).applying(t0.transform)) { bad.append("内容の位置") }
            if !dark(q2, at: CGPoint(x: 125, y: 125).applying(t2.transform)) { bad.append("切り抜きのずれたページの内容の位置") }
            let ann = q0.annotations
            if let a = ann.first(where: { $0.type == "Square" }) { if !nearRect(a.bounds, CGRect(x: 300, y: 600, width: 100, height: 50).applying(t0.transform)) { bad.append("四角 \(a.bounds)") } } else { bad.append("四角がない") }
            if let a = ann.first(where: { $0.type == "Line" && Measure.data(of: $0) == nil }) {
                let st = CGPoint(x: a.bounds.minX + a.startPoint.x, y: a.bounds.minY + a.startPoint.y), en = CGPoint(x: a.bounds.minX + a.endPoint.x, y: a.bounds.minY + a.endPoint.y)
                if !(nearPt(st, CGPoint(x: 210, y: 310).applying(t0.transform)) && nearPt(en, CGPoint(x: 390, y: 410).applying(t0.transform))) { bad.append("線の端 \(st) \(en)") }
            } else { bad.append("線がない") }
            if let a = ann.first(where: { $0.type == "FreeText" && ($0.contents ?? "").contains("テキストボックス") }) {
                if !near(a.font?.pointSize ?? 0, 18 * s, 0.6) || !nearPt(a.bounds.origin, CGPoint(x: 60, y: 520).applying(t0.transform)) { bad.append("テキスト \(a.font?.pointSize ?? 0) \(a.bounds)") }
            } else { bad.append("テキストがない") }
            if let a = ann.first(where: { $0.type == "Ink" && Measure.data(of: $0) == nil }) {
                let pb = (a.paths ?? []).reduce(CGRect.null) { $0.union($1.bounds) }.offsetBy(dx: a.bounds.minX, dy: a.bounds.minY)
                if !nearRect(pb, CGRect(x: 385, y: 455, width: 140, height: 90).applying(t0.transform)) { bad.append("手書き \(pb)") }
            } else { bad.append("手書きがない") }
            if let a = ann.first(where: { $0.type == "Highlight" }) {
                let qs = (a.quadrilateralPoints ?? []).map { CGPoint(x: a.bounds.minX + $0.pointValue.x, y: a.bounds.minY + $0.pointValue.y) }
                if !(qs.count == 4 && nearPt(qs[1], CGPoint(x: 220, y: 264).applying(t0.transform)) && nearPt(qs[2], CGPoint(x: 100, y: 250).applying(t0.transform))) { bad.append("ハイライト \(qs)") }
            } else { bad.append("ハイライトがない") }
            // 測った長さ（実寸）は変わらない
            if let lab = ann.first(where: { $0.type == "FreeText" && Measure.group(of: $0) != nil }) {
                if (lab.contents ?? "") != labelBefore { bad.append("測定 \(lab.contents ?? "") ≠ \(labelBefore)") }
            } else { bad.append("測定がない") }
            // 画像スタンプ：直後は注釈、保存後は内容に焼き込まれる。どちらも新しい位置に見える
            let stampCenter = CGPoint(x: stampRect.midX, y: stampRect.minY + 8).applying(t0.transform)
            if d === fileDoc {
                if let st = ann.first(where: { ImageStamp.isImageStamp($0) }) { if !nearRect(st.bounds, stampRect.applying(t0.transform)) { bad.append("スタンプ \(st.bounds)") } } else { bad.append("スタンプがない") }
            } else if !dark(q0, at: stampCenter) && !(q0.annotations.contains { ImageStamp.isImageStamp($0) }) { bad.append("保存後のスタンプ") }
            if let lk = ann.first(where: { $0.type == "Link" }), let dest = lk.destination ?? (lk.action as? PDFActionGoTo)?.destination, let dp = dest.page {
                if !(d.index(for: dp) == 2 && nearPt(dest.point, CGPoint(x: 100, y: 500).applying(t2.transform))) { bad.append("リンク先 \(d.index(for: dp)) \(dest.point)") }
            } else { bad.append("リンクがない") }
            if let od = d.outlineRoot?.child(at: 0)?.destination, let op = od.page {
                if !(d.index(for: op) == 2 && nearPt(od.point, CGPoint(x: 120, y: 600).applying(t2.transform))) { bad.append("しおり \(d.index(for: op)) \(od.point)") }
            } else { bad.append("しおりがない") }
            check(r.changed == 3 && bad.isEmpty, "ページの大きさをそろえる（\(label)）：内容・注釈・リンク・しおりが同じだけ動く (\(bad.isEmpty ? "ずれなし" : bad.joined(separator: "、")))")
        }
        if let png = saved?.page(at: 0)?.thumbnail(of: NSSize(width: 600, height: 850), for: .mediaBox).tiffRepresentation {
            try? NSBitmapImageRep(data: png)?.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("pagesize-result.png"))
        }
        // ページの差し替え（墨消し・フラット化と同じ）：読み込んだしおり付きの文書でも、保存後のしおりが新しいページを指す
        do {
            let od = PDFDocument()
            for i in 0..<2 { if let p = Operations.blankPage() { od.insert(p, at: i) } }
            let rt = PDFOutline(); od.outlineRoot = rt
            for i in 0..<2 { let o = PDFOutline(); o.label = "p\(i + 1)"; o.destination = PDFDestination(page: od.page(at: i)!, at: CGPoint(x: 0, y: 500)); rt.insertChild(o, at: i) }
            if let ld = od.dataRepresentation().flatMap(PDFDocument.init(data:)), let lp = ld.page(at: 0), let np = Compositor.rebuild(lp, overlay: { _, _ in }) {
                Compositor.replacePage(in: ld, at: 0, with: np)
                let markedAfterReplace = Compositor.outlineEdited(ld)
                let re = Compositor.serialize(ld).flatMap(PDFDocument.init(data:))
                let pages = (0..<(re?.outlineRoot?.numberOfChildren ?? 0)).compactMap { i in re?.outlineRoot?.child(at: i)?.destination?.page.map { re!.index(for: $0) } }
                check(pages == [0, 1] && !markedAfterReplace, "ページを差し替えても（墨消し・フラット化）、印は付かず（フォームなどを失わない）、保存後のしおりが正しいページを指す (\(pages), 印 \(markedAfterReplace))")
            } else { check(false, "ページの差し替え：準備") }
        }
        // しおりを変えた文書でページを並べ替えても、動かしたページを指すしおりとリンクが保存に残る
        do {
            let base = PDFDocument()
            for i in 0..<3 { if let p = Operations.blankPage() { base.insert(p, at: i) } }
            let rt = PDFOutline(); base.outlineRoot = rt
            for i in 0..<3 { let o = PDFOutline(); o.label = "p\(i + 1)"; o.destination = PDFDestination(page: base.page(at: i)!, at: CGPoint(x: 0, y: 500)); rt.insertChild(o, at: i) }
            let lk = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 20), forType: .link, withProperties: nil)
            lk.destination = PDFDestination(page: base.page(at: 2)!, at: CGPoint(x: 0, y: 300)); base.page(at: 0)?.addAnnotation(lk)
            if let fd = base.dataRepresentation().flatMap(PDFDocument.init(data:)), let o0 = fd.outlineRoot?.child(at: 0) {
                let sd = PDFStudioDocument.makeNew(fd, title: "move.pdf", edited: false)
                OutlineEdit.rename(o0, to: "最初", in: sd)   // しおりを変えた印が付く
                Compositor.movePages(in: fd, rows: [2], to: 0)   // 3 ページ目を先頭へ
                let re = Compositor.serialize(fd).flatMap(PDFDocument.init(data:))
                let ol = (0..<(re?.outlineRoot?.numberOfChildren ?? 0)).map { i in re?.outlineRoot?.child(at: i)?.destination?.page.map { re!.index(for: $0) } ?? -1 }
                let la = re?.page(at: 1)?.annotations.first { $0.type == "Link" }
                let lt = (la?.destination ?? (la?.action as? PDFActionGoTo)?.destination)?.page.map { re!.index(for: $0) } ?? -1
                check(ol == [1, 2, 0] && lt == 0 && re?.outlineRoot?.child(at: 0)?.label == "最初",
                      "しおりを変えた文書でページを並べ替えても、しおりとリンクの移動先が保存に残る (しおり \(ol), リンク → \(lt))")
            } else { check(false, "並べ替え：準備") }
        }
        // しおりのない、リンクだけの文書：差し替えても印は付かず、同じページ・ほかのページへのリンクの移動先が保存に残る
        do {
            // 読み込んだ文書にリンクを置くと保存で移動先が消える（PDFKit の制限・別の不具合）ので、作った文書でリンクを置いてから読み込む
            let base = PDFDocument()
            for i in 0..<3 { if let p = Operations.blankPage() { base.insert(p, at: i) } }
            let l1 = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 20), forType: .link, withProperties: nil)
            l1.destination = PDFDestination(page: base.page(at: 1)!, at: CGPoint(x: 0, y: 300)); base.page(at: 0)?.addAnnotation(l1)
            let l2 = PDFAnnotation(bounds: CGRect(x: 10, y: 40, width: 50, height: 20), forType: .link, withProperties: nil)
            l2.destination = PDFDestination(page: base.page(at: 1)!, at: CGPoint(x: 0, y: 200)); base.page(at: 1)?.addAnnotation(l2)
            if let fd = base.dataRepresentation().flatMap(PDFDocument.init(data:)), let p1 = fd.page(at: 1), let np = Compositor.rebuild(p1, overlay: { _, _ in }) {
                Compositor.replacePage(in: fd, at: 1, with: np)
                let marked = Compositor.outlineEdited(fd)
                let re = Compositor.serialize(fd).flatMap(PDFDocument.init(data:))
                func target(_ page: Int) -> Int? {
                    let a = re?.page(at: page)?.annotations.first { $0.type == "Link" }
                    let d = a?.destination ?? (a?.action as? PDFActionGoTo)?.destination
                    return d?.page.map { re!.index(for: $0) }
                }
                check(!marked && target(0) == 1 && target(1) == 1,
                      "リンクだけの文書でページを差し替えても、印は付かず、リンク先が保存に残る (印 \(marked), 1 ページ目 → \(String(describing: target(0))), 2 ページ目 → \(String(describing: target(1))))")
            } else { check(false, "リンクだけの文書：準備") }
        }
        // ポップアップの付いた付箋：そろえて保存しても、ポップアップは 1 つで、新しい位置にある
        do {
            let pd = PDFDocument()
            if let p = Operations.blankPage(size: CGSize(width: 612, height: 792)) { pd.insert(p, at: 0) }
            let note = PDFAnnotation(bounds: CGRect(x: 100, y: 100, width: 20, height: 20), forType: .text, withProperties: nil)
            note.contents = "付箋"
            let pop = PDFAnnotation(bounds: CGRect(x: 200, y: 200, width: 150, height: 100), forType: .popup, withProperties: nil)
            note.popup = pop
            pd.page(at: 0)?.addAnnotation(note); pd.page(at: 0)?.addAnnotation(pop)
            // 開き直した文書で試す（ファイルから開いたときと同じ形）
            if let re = pd.dataRepresentation().flatMap(PDFDocument.init(data:)), let rp = re.page(at: 0), let plan = PageSize.plan(rp, paper: PageSize.papers[1].size, onlyShrink: false) {
                PageSize.normalize(re, pages: [0], paper: PageSize.papers[1].size, onlyShrink: false)
                let again = Compositor.serialize(re).flatMap(PDFDocument.init(data:))
                let pops = again?.page(at: 0)?.annotations.filter { $0.type == "Popup" } ?? []
                let want = CGRect(x: 200, y: 200, width: 150, height: 100).applying(plan.transform)
                check(pops.count == 1 && abs(pops[0].bounds.minX - want.minX) < 1.5 && abs(pops[0].bounds.minY - want.minY) < 1.5,
                      "ページの大きさをそろえる：ポップアップは 1 つのまま新しい位置へ (\(pops.map { "\($0.bounds)" }))")
            } else { check(false, "ページの大きさをそろえる：ポップアップの準備") }
        }
        // ラベルを消した測定も、線と縮尺を直す（測った長さは変わらない）
        do {
            let md = PDFDocument()
            if let p = Operations.blankPage(size: CGSize(width: 612, height: 792)) { md.insert(p, at: 0) }
            let mm = Measure.make(kind: "distance", points: [CGPoint(x: 100, y: 400), CGPoint(x: 400, y: 400)], scale: .standard, color: .red, lineWidth: 1)
            md.page(at: 0)?.addAnnotation(mm.shape)   // ラベルは付けない
            let before = Measure.data(of: mm.shape).map { Measure.value(kind: $0.kind, points: Measure.absolute($0, origin: mm.shape.bounds.origin), scale: $0.scale).text } ?? ""
            if let plan = md.page(at: 0).flatMap({ PageSize.plan($0, paper: PageSize.papers[1].size, onlyShrink: false) }) {
                PageSize.normalize(md, pages: [0], paper: PageSize.papers[1].size, onlyShrink: false)
                let sh = md.page(at: 0)?.annotations.first { Measure.data(of: $0) != nil }
                let dd = sh.flatMap { Measure.data(of: $0) }
                let pts = dd.map { Measure.absolute($0, origin: sh!.bounds.origin) } ?? []
                let after = dd.map { Measure.value(kind: $0.kind, points: pts, scale: $0.scale).text } ?? "-"
                let want = CGPoint(x: 100, y: 400).applying(plan.transform)
                let endOk = sh.map { abs($0.bounds.minX + $0.startPoint.x - want.x) < 1.5 && abs($0.bounds.minY + $0.startPoint.y - want.y) < 1.5 } ?? false
                check(after == before && pts.count == 2 && abs(pts[0].x - want.x) < 1.5 && endOk,
                      "ページの大きさをそろえる：ラベルを消した測定も線と縮尺を直す (\(before) → \(after))")
            } else { check(false, "ページの大きさをそろえる：ラベルのない測定の準備") }
        }
        // 大きいページだけ縮める：A4 のページを A3 にしても拡大しない（用紙だけ大きくなり、内容は同じ大きさで中央）
        if let small = Operations.blankPage(size: PageSize.papers[1].size), let plan = PageSize.plan(small, paper: PageSize.papers[0].size, onlyShrink: true) {
            check(plan.scale == 1, "ページの大きさをそろえる：「大きいページだけ縮める」では拡大しない (倍率 \(plan.scale))")
        } else { check(false, "ページの大きさをそろえる：「大きいページだけ縮める」") }
        // すでに同じ大きさなら変えない
        if let same = Operations.blankPage(size: PageSize.papers[1].size) {
            check(PageSize.plan(same, paper: PageSize.papers[1].size, onlyShrink: false) == nil, "ページの大きさをそろえる：すでに同じ大きさのページは変えない")
        }
    }

    /// 実際のマウス・キーのイベントで操作する（テンキーの拡大・縮小、手のひらの慣性スクロール）
    static func interactionTests(doc: PDFDocument) {
        let d = PDFStudioDocument()
        d.setInitialPDF(doc)
        d.makeWindowControllers()
        d.showWindows()
        guard let wc = d.windowControllers.first as? MainWindowController, let win = wc.window,
              let clip = wc.editor.documentView?.enclosingScrollView?.contentView else { check(false, "操作テストの準備"); return }
        win.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 900), display: true)
        let ed = wc.editor
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        pump(0.5)
        func key(_ code: UInt16, numpad: Bool) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: numpad ? [.numericPad] : [], timestamp: 0, windowNumber: win.windowNumber,
                             context: nil, characters: code == 69 ? "+" : "-", charactersIgnoringModifiers: code == 69 ? "+" : "-", isARepeat: false, keyCode: code)!
        }
        ed.autoScales = false
        ed.scaleFactor = 1
        ed.keyDown(with: key(69, numpad: true))
        let up = ed.scaleFactor
        ed.keyDown(with: key(78, numpad: true))
        check(up > 1.01 && abs(ed.scaleFactor - 1) < 0.01, "テンキーの ＋／－ で拡大・縮小 (\(String(format: "%.2f", up)) → \(String(format: "%.2f", ed.scaleFactor)))")

        // 手のひらで払って離すと滑る
        ed.tool = .hand
        if let mid = ed.document?.page(at: 3) { ed.go(to: mid) }
        pump(0.2)
        func mouse(_ type: NSEvent.EventType, _ y: CGFloat, _ t: TimeInterval) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: 600, y: y), modifierFlags: [], timestamp: t,
                               windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func drag(release: TimeInterval) -> CGFloat {
            let t0 = ProcessInfo.processInfo.systemUptime
            ed.mouseDown(with: mouse(.leftMouseDown, 300, t0))
            ed.mouseDragged(with: mouse(.leftMouseDragged, 360, t0 + 0.02))
            ed.mouseDragged(with: mouse(.leftMouseDragged, 420, t0 + 0.04))
            let before = clip.bounds.origin.y
            ed.mouseUp(with: mouse(.leftMouseUp, 420, t0 + release))
            return before
        }
        // 手を上に動かすと、文書の先（下のほう）が見えてくる
        let pageBefore = ed.currentPage.flatMap { ed.document?.index(for: $0) } ?? 0
        let topBefore = ed.convert(NSPoint(x: 600, y: ed.bounds.maxY - 5), to: ed.currentPage!).y
        let y0 = drag(release: 0.05)
        let gliding = ed.isGliding
        pump(0.4)
        let moved = abs(clip.bounds.origin.y - y0)
        check(gliding && moved > 100, "手のひらで払うと滑る (離したあと \(Int(moved)) pt)")
        let pageAfter = ed.currentPage.flatMap { ed.document?.index(for: $0) } ?? 0
        check(pageAfter > pageBefore || (pageAfter == pageBefore && ed.convert(NSPoint(x: 600, y: ed.bounds.maxY - 5), to: ed.currentPage!).y < topBefore), "手の動きに合わせて文書が動く (ページ \(pageBefore + 1) → \(pageAfter + 1)、上端 \(Int(topBefore)) → \(Int(ed.convert(NSPoint(x: 600, y: ed.bounds.maxY - 5), to: ed.currentPage!).y))、flipped=\(clip.isFlipped))")
        pump(2.5)
        check(!ed.isGliding, "滑ったあと止まる")
        // 離す前に止めていたら滑らない
        if let mid = ed.document?.page(at: 3) { ed.go(to: mid) }
        pump(0.2)
        let y1 = drag(release: 0.3)
        pump(0.3)
        check(!ed.isGliding && abs(clip.bounds.origin.y - y1) < 1, "止めてから離すと滑らない")
        // 滑っている途中にキーを押すと止まる
        if let mid = ed.document?.page(at: 3) { ed.go(to: mid) }
        pump(0.2)
        _ = drag(release: 0.05)
        pump(0.05)
        ed.keyDown(with: key(53, numpad: false))
        check(!ed.isGliding, "滑っている途中にキーを押すと止まる")
        ed.tool = .select
        win.close()
    }

    /// 並べて表示：タブの文書を 1 つのウィンドウに並べ、操作はその画面の文書に届く
    static func splitTests(outDir: URL) {
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func makeDoc(_ title: String, pages: Int) -> PDFStudioDocument {
            let pdf = PDFDocument()
            for _ in 0..<pages { if let p = Operations.blankPage() { pdf.insert(p, at: pdf.pageCount) } }
            let d = PDFStudioDocument()
            d.setInitialPDF(pdf)
            d.displayName = title
            d.makeWindowControllers()
            return d
        }
        let docs = [makeDoc("A", pages: 2), makeDoc("B", pages: 3), makeDoc("C", pages: 4)]
        let wcs = docs.compactMap { $0.windowControllers.first as? MainWindowController }
        guard wcs.count == 3, let w0 = wcs[0].window else { check(false, "並べて表示の準備"); return }
        w0.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 900), display: true)
        docs[0].showWindows()
        for wc in wcs.dropFirst() { if let w = wc.window { w0.addTabbedWindow(w, ordered: .above) } }
        pump(0.5)
        check((w0.tabbedWindows?.count ?? 0) == 3, "3 つの文書をタブで開く (\(w0.tabbedWindows?.count ?? 0))")

        // 左右に 2 画面
        wcs[0].applySplit(.horizontal)
        pump(0.5)
        let root = w0.contentView as? SplitRootView
        let panes = root?.panes ?? []
        let widths = panes.map { Int($0.frame.width) }
        check(panes.count == 2 && wcs[0].splitMode == .horizontal && abs((widths.first ?? 0) - (widths.last ?? 0)) < 40 && (widths.first ?? 0) > 600,
              "左右に 2 画面 (幅 \(widths))")
        // 並べた相手（タブの順で次の文書）
        guard let partner = wcs[0].splitPanes.first, let pdoc = partner.document as? PDFStudioDocument else { check(false, "並べた相手"); return }
        check(partner.embeddedIn === wcs[0] && !(partner.window?.isVisible ?? true) && (w0.tabbedWindows?.count ?? 1) == 2, "並べた文書のウィンドウは隠れ、タブから外れる (見える: \(partner.window?.isVisible ?? true)、タブ \(w0.tabbedWindows?.count ?? 1))")
        if let rep = root?.bitmapImageRepForCachingDisplay(in: root!.bounds) {
            root!.cacheDisplay(in: root!.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("split_\(I18n.lang).png"))
        }
        // メニューの操作（拡大）は、その画面の文書に届く
        let e0 = wcs[0].editor, e1 = partner.editor
        e0.autoScales = false; e1.autoScales = false
        e0.scaleFactor = 1; e1.scaleFactor = 1
        _ = e1.tryToPerform(#selector(MainWindowController.zoomInAction(_:)), with: nil)
        check(e1.scaleFactor > 1.01 && abs(e0.scaleFactor - 1) < 0.01, "右の画面の操作は右の文書に効く (左 \(String(format: "%.2f", e0.scaleFactor)) / 右 \(String(format: "%.2f", e1.scaleFactor)))")
        check(e1.undoManager === pdoc.undoManager && e0.undoManager === docs[0].undoManager, "取り消しはその画面の文書のもの")
        // 操作中の画面に枠
        let ok = w0.makeFirstResponder(e1)
        wcs[0].updateActivePane()
        // 並べて表示しているウィンドウは、別のタブから相手に選ばない（中の文書が行方不明にならないように）
        let others = wcs.filter { $0 !== wcs[0] && $0 !== partner }
        check(others.allSatisfy { !$0.tabPartners().contains { $0 === wcs[0] || $0 === partner } }, "並べて表示中のウィンドウは、ほかのタブの相手にしない")
        check(pdoc.windowForSheet === w0, "並べた文書の保存・印刷のシートは、並べているウィンドウに出る")
        check(panes.count == 2 && !panes[0].isActive && panes[1].isActive, "操作中の画面に枠が付く (\(ok), \(String(describing: w0.firstResponder.map { type(of: $0) })))")
        // ページを削除する操作も、その文書だけに効く
        let before = pdoc.pdf.pageCount
        _ = e1.tryToPerform(#selector(MainWindowController.insertBlankPage(_:)), with: nil)
        check(pdoc.pdf.pageCount == before + 1 && docs[0].pdf.pageCount == 2, "ページの挿入はその画面の文書だけ (A \(docs[0].pdf.pageCount) / 相手 \(before) → \(pdoc.pdf.pageCount) ページ)")

        // 上下・すべて
        wcs[0].applySplit(.vertical)
        pump(0.4)
        let vp = (w0.contentView as? SplitRootView)?.panes ?? []
        check(vp.count == 2 && vp[0].frame.width > 1000 && w0.frame.width >= 1399, "上下に 2 画面 (\(vp.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" }))")
        wcs[0].applySplit(.grid)
        pump(0.4)
        let gp = (w0.contentView as? SplitRootView)?.panes ?? []
        check(gp.count == 3 && wcs.allSatisfy { $0 === wcs[0] || $0.embeddedIn === wcs[0] }, "すべて並べる (\(gp.count) 画面)")
        // 1 画面に戻すと、タブに戻る
        wcs[0].applySplit(.single)
        pump(0.4)
        check(!(w0.contentView is SplitRootView) && w0.contentViewController === wcs[0].rootController && (w0.tabbedWindows?.count ?? 0) == 3
              && wcs.allSatisfy { $0.embeddedIn == nil } && wcs[1].window?.contentViewController === wcs[1].rootController,
              "1 画面に戻すとタブに戻る (タブ \(w0.tabbedWindows?.count ?? 0))")
        // 並べている文書を 1 つ外す
        wcs[0].applySplit(.grid)
        pump(0.3)
        wcs[0].removePane(wcs[2])
        pump(0.3)
        check(wcs[0].splitPanes.count == 1 && wcs[2].embeddedIn == nil && wcs[2].window?.contentViewController === wcs[2].rootController, "並べた文書を 1 つ外す")
        wcs[0].applySplit(.single)
        for d in docs { d.updateChangeCount(.changeCleared); d.close() }
    }

    /// 寸法の測定（距離・周長・面積・縮尺・キャリブレーション・頂点の調整・保存）
    static func measureTests(outDir: URL) {
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        // 計算
        let mm = MeasureScale.standard
        check(Measure.value(kind: "distance", points: [.zero, CGPoint(x: 72, y: 0)], scale: mm).text == "25.4 mm", "72pt は 25.4 mm（1:1）")
        let m100 = MeasureScale(factor: MeasureScale.factor(ratio: 100, unit: "m"), unit: "m", label: "1:100", ratio: 100, decimals: 2)
        let sq = [CGPoint.zero, CGPoint(x: 72, y: 0), CGPoint(x: 72, y: 72), CGPoint(x: 0, y: 72)]
        check(Measure.value(kind: "area", points: sq, scale: m100).text == "6.45 m²", "1 インチ角は 1:100 で 6.45 m² (\(Measure.value(kind: "area", points: sq, scale: m100).text))")
        check(Measure.value(kind: "perimeter", points: sq, scale: mm).text == "76.2 mm", "周長（開いた折れ線 3 辺）")

        // 画面で操作する
        let pdf = PDFDocument()
        for _ in 0..<2 { if let p = Operations.blankPage() { pdf.insert(p, at: pdf.pageCount) } }
        let d = PDFStudioDocument()
        d.setInitialPDF(pdf)
        d.makeWindowControllers()
        d.showWindows()
        guard let wc = d.windowControllers.first as? MainWindowController, let win = wc.window, let page = pdf.page(at: 0) else { check(false, "測定の準備"); return }
        win.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 900), display: true)
        let ed = wc.editor
        ed.autoScales = false
        ed.scaleFactor = 1
        ed.go(to: CGRect(x: 0, y: 500, width: 100, height: 100), on: page)
        pump(0.4)
        func wp(_ p: CGPoint) -> NSPoint { ed.convert(ed.convert(p, from: page), to: nil) }
        func ev(_ t: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: wp(p), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        func drag(_ a: CGPoint, _ b: CGPoint) {
            ed.mouseDown(with: ev(.leftMouseDown, a))
            ed.mouseDragged(with: ev(.leftMouseDragged, CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)))
            ed.mouseDragged(with: ev(.leftMouseDragged, b))
            ed.mouseUp(with: ev(.leftMouseUp, b))
        }
        func click(_ p: CGPoint, clicks: Int = 1) {
            ed.mouseDown(with: ev(.leftMouseDown, p, clicks: clicks))
            ed.mouseUp(with: ev(.leftMouseUp, p, clicks: clicks))
        }
        let measures = { page.annotations.filter { Measure.data(of: $0) != nil } }
        // ラベルの数値（マウスの座標の丸めで少しずれてよい）
        func num(_ s: String?) -> Double { Double((s ?? "").components(separatedBy: " ").first?.replacingOccurrences(of: ",", with: "") ?? "") ?? -1 }
        func near(_ s: String?, _ v: Double, _ tol: Double = 0.25) -> Bool { abs(num(s) - v) <= tol }
        // 距離
        ed.tool = .measureDistance
        drag(CGPoint(x: 100, y: 600), CGPoint(x: 172, y: 600))
        let dist = measures().first
        let distLabel = dist.flatMap { Measure.label(in: ed.groupMembers(of: $0)) }
        check(dist != nil && near(distLabel?.contents, 25.4) && distLabel?.contents?.hasSuffix(" mm") == true && page.annotations.count == 2, "距離を測る（ドラッグ、\(distLabel?.contents ?? "なし")）")
        // 面積（クリックで頂点、ダブルクリックで確定）
        ed.tool = .measureArea
        click(CGPoint(x: 100, y: 400)); click(CGPoint(x: 172, y: 400)); click(CGPoint(x: 172, y: 472))
        click(CGPoint(x: 100, y: 472)); click(CGPoint(x: 100, y: 472), clicks: 2)
        let area = measures().first { Measure.data(of: $0)?.kind == "area" }
        let areaLabel = area.flatMap { Measure.label(in: ed.groupMembers(of: $0)) }
        check(area.flatMap(Measure.data(of:))?.points.count == 4 && areaLabel?.contents == "645.2 mm²", "面積を測る（クリック 4 点＋ダブルクリック、\(areaLabel?.contents ?? "なし")）")
        // 周長（Enter で確定、Backspace で 1 つ戻る）
        ed.tool = .measurePerimeter
        click(CGPoint(x: 300, y: 400)); click(CGPoint(x: 372, y: 400)); click(CGPoint(x: 500, y: 300))
        let bs = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51)!
        ed.keyDown(with: bs)
        click(CGPoint(x: 372, y: 472))
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        ed.keyDown(with: enter)
        let per = measures().first { Measure.data(of: $0)?.kind == "perimeter" }
        let perLabel = per.flatMap { Measure.label(in: ed.groupMembers(of: $0)) }
        check(per.flatMap(Measure.data(of:))?.points.count == 3 && perLabel?.contents == "50.8 mm", "周長を測る（Backspace で戻して Enter で確定、\(perLabel?.contents ?? "なし")）")
        pump(0.2)
        if let cv = win.contentView, let rep = cv.bitmapImageRepForCachingDisplay(in: cv.bounds) {
            cv.cacheDisplay(in: cv.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("measure.png"))
        }
        savePNG(page, outDir.appendingPathComponent("measure_page.png"))

        // 頂点をドラッグして調整し、取り消す
        if let dist, let distLabel {
            ed.tool = .select
            ed.selectAnnotation(dist)
            drag(CGPoint(x: 172, y: 600), CGPoint(x: 244, y: 600))
            let adjusted = distLabel.contents
            let original = num(distLabel.contents)
            d.undoManager?.undo()
            check(near(adjusted, 50.8, 0.5) && near(distLabel.contents, 25.4) && original > 50, "頂点をドラッグして調整・取り消し (\(adjusted ?? "") → \(distLabel.contents ?? ""))")
            // まとめて動かしても、頂点は一緒に動く（値は変わらない）
            let labelX = distLabel.bounds.minX
            let valueBefore = distLabel.contents
            let x0 = Measure.data(of: dist).map { Measure.absolute($0, origin: dist.bounds.origin)[0].x } ?? 0
            drag(CGPoint(x: 136, y: 600), CGPoint(x: 156, y: 640))
            let x1 = Measure.data(of: dist).map { Measure.absolute($0, origin: dist.bounds.origin)[0].x } ?? 0
            check(abs(distLabel.bounds.minX - labelX - 20) < 1.5 && distLabel.contents == valueBefore && abs(x1 - x0 - 20) < 1.5,
                  "測定を動かすとラベルも動き、値は同じ (ラベル \(String(format: "%.1f", distLabel.bounds.minX - labelX)) pt、頂点 \(String(format: "%.1f", x1 - x0)) pt)")
        }
        // 縮尺を変えると既存の測定も変わる
        let changed = ed.setMeasureScale(m100, all: true)
        check(changed == 3 && near(distLabel?.contents, 2.54, 0.02) && distLabel?.contents?.hasSuffix(" m") == true, "縮尺 1:100 (m) を既存の測定に適用 (\(changed) 件, \(distLabel?.contents ?? ""))")
        d.undoManager?.undo()
        check(near(distLabel?.contents, 25.4) && distLabel?.contents?.hasSuffix(" mm") == true, "縮尺の変更を取り消す (\(distLabel?.contents ?? ""))")
        // キャリブレーション：基準線の長さ（pt）を受け取る
        var calibrated: CGFloat = 0
        ed.tool = .measureDistance
        ed.calibrating = { calibrated = $0 }
        let before = page.annotations.count
        drag(CGPoint(x: 100, y: 200), CGPoint(x: 244, y: 200))
        check(abs(calibrated - 144) < 0.5 && page.annotations.count == before && ed.calibrating == nil, "キャリブレーションの基準線 (\(String(format: "%.1f", calibrated)) pt、測定は増えない)")
        // 保存して開き直しても、測定として調整できる
        if let data = pdf.dataRepresentation(), let re = PDFDocument(data: data), let rp = re.page(at: 0) {
            let ms = rp.annotations.filter { Measure.data(of: $0) != nil }
            let labels = rp.annotations.filter { Measure.group(of: $0) != nil && $0.type == "FreeText" }.compactMap(\.contents).sorted()
            check(ms.count == 3 && labels.contains { near($0, 25.4) } && labels.contains("645.2 mm²"), "保存しても測定のまま残る (\(ms.count) 件: \(labels))")
        }
        d.updateChangeCount(.changeCleared)
        d.close()
    }

    /// 読み込んだ文書（ファイルから開いた文書）での測定・スタンプ・TIFF の保存と、TIFF を開く流れ
    static func loadedDocTests(outDir: URL) {
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func render(_ p: PDFPage) -> NSBitmapImageRep? { Render.pageAsDisplayed(p, dpi: 72).tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)) }
        // 測定 3 つ（＋画像スタンプ 1 つ）を、ファイルから開いた文書に置いて保存し、開き直す
        for withStamp in [false, true] {
            let base = PDFDocument(); base.insert(Operations.blankPage()!, at: 0)
            guard let loaded = PDFDocument(data: base.dataRepresentation()!), let page = loaded.page(at: 0) else { continue }
            let kinds: [(String, [CGPoint])] = [("distance", [CGPoint(x: 100, y: 700), CGPoint(x: 172, y: 700)]),
                                                ("perimeter", [CGPoint(x: 100, y: 500), CGPoint(x: 172, y: 500), CGPoint(x: 172, y: 572)]),
                                                ("area", [CGPoint(x: 300, y: 300), CGPoint(x: 372, y: 300), CGPoint(x: 372, y: 372), CGPoint(x: 300, y: 372)])]
            for (k, pts) in kinds {
                let m = Measure.make(kind: k, points: pts, scale: .standard, color: .red, lineWidth: 1)
                page.addAnnotation(m.shape); page.addAnnotation(m.label)
            }
            if withStamp, let img = StampRenderer.make(.approved), let st = ImageStamp.make(image: img, bounds: CGRect(x: 350, y: 650, width: 120, height: 76)) { page.addAnnotation(st) }
            let saved1 = Compositor.serialize(loaded).flatMap(PDFDocument.init(data:))
            let p1 = saved1?.page(at: 0)
            let ms1 = p1?.annotations.filter { Measure.data(of: $0) != nil } ?? []
            // 開き直した文書で縮尺を変え、頂点を動かして、もう一度保存して開き直す
            let before = p1.flatMap(render)   // 調整する前の見た目
            var rescaled = false
            if let p1 {
                for shape in ms1 {
                    guard let g = Measure.group(of: shape), let label = p1.annotations.first(where: { $0.userName == g && $0 !== shape && $0.type == "FreeText" }), let d = Measure.data(of: shape) else { continue }
                    var pts = Measure.absolute(d, origin: shape.bounds.origin)
                    if d.kind == "distance" { pts[1].x += 72 }
                    let m100 = MeasureScale(factor: MeasureScale.factor(ratio: 100, unit: "m"), unit: "m", label: "1:100", ratio: 100, decimals: 2)
                    Measure.apply(kind: d.kind, points: pts, scale: m100, shape: shape, label: label)
                    rescaled = true
                }
            }
            let saved2 = saved1.flatMap { Compositor.serialize($0) }.flatMap(PDFDocument.init(data:))
            let p2 = saved2?.page(at: 0)
            let ms2 = p2?.annotations.filter { Measure.data(of: $0) != nil } ?? []
            let labels2 = p2?.annotations.filter { Measure.group(of: $0) != nil && $0.type == "FreeText" }.compactMap(\.contents).sorted() ?? []
            let after = p2.flatMap(render)
            // 距離のラベルのあたりの見た目が変わっている（古い見た目のままではない）
            var changedPixels = 0
            if let before, let after {
                for x in stride(from: 100, to: 260, by: 2) { for y in stride(from: 842 - 715, to: 842 - 685, by: 2) {
                    if let a = before.colorAt(x: x, y: y), let b = after.colorAt(x: x, y: y), abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) > 0.3 { changedPixels += 1 }
                } }
            }
            let stamps2 = p2?.annotations.filter(ImageStamp.isImageStamp).count ?? 0
            check(ms1.count == 3 && ms2.count == 3 && rescaled && labels2.contains("5.08 m") && changedPixels > 5 && (!withStamp || stamps2 == 1),
                  "ファイルから開いた文書で測定を保存・調整して保存し直す\(withStamp ? "（スタンプあり）" : "") (\(ms1.count)→\(ms2.count) 件、\(labels2)、見た目の変化 \(changedPixels)、スタンプ \(stamps2))")
        }

        // TIFF を開く流れ（文書の仕組みから開く）：名前のない新しい文書になり、元の TIFF は上書きしない
        let tiffURL = fixtures.appendingPathComponent("multipage.tif")
        var opened: NSDocument?
        var done = false
        NSDocumentController.shared.openDocument(withContentsOf: tiffURL, display: true) { d, _, _ in opened = d; done = true }
        for _ in 0..<100 where !done { pump(0.05) }
        let od = opened as? PDFStudioDocument
        // 見ただけなら変更ありにしない（閉じるときに確かめない。元の TIFF は残っている）
        check(od?.pdf.pageCount == 3 && od?.fileURL == nil && od?.isDocumentEdited == false && od?.displayName == "multipage.pdf",
              "TIFF を開くと名前のない PDF の文書になり、閉じるときに確かめない (\(od?.pdf.pageCount ?? 0) ページ、\(od?.displayName ?? "なし")、保存先 \(od?.fileURL?.lastPathComponent ?? "なし"))")
        od?.updateChangeCount(.changeCleared)
        od?.close()

        // 256 ページの TIFF にスタンプを置いて保存する（PDFSTUDIO_BENCH_TIFF のときだけ）
        if let bench = ProcessInfo.processInfo.environment["PDFSTUDIO_BENCH_TIFF"], let data = try? Data(contentsOf: URL(fileURLWithPath: bench), options: .mappedIfSafe),
           let pdfData = try? TiffImport.pdfData(from: data), let doc = PDFDocument(data: pdfData) {
            var t = Date()
            let plain = Compositor.serialize(doc)
            let plainTime = Date().timeIntervalSince(t)
            if let img = StampRenderer.make(.approved), let p0 = doc.page(at: 0), let st = ImageStamp.make(image: img, bounds: CGRect(x: 100, y: 100, width: 150, height: 95)) { p0.addAnnotation(st) }
            t = Date()
            let withStamp = Compositor.serialize(doc)
            let stampTime = Date().timeIntervalSince(t)
            let re = withStamp.flatMap(PDFDocument.init(data:))
            var same = true
            for i in [0, 200] {
                guard let a = doc.page(at: i), let b = re?.page(at: i) else { same = false; continue }
                let x = a.thumbnail(of: NSSize(width: 300, height: 400), for: .mediaBox), y = b.thumbnail(of: NSSize(width: 300, height: 400), for: .mediaBox)
                if i == 200, x.tiffRepresentation != y.tiffRepresentation {
                    let ra = x.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)), rb = y.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))
                    var diff = 0
                    for px in stride(from: 0, to: 300, by: 5) { for py in stride(from: 0, to: 400, by: 5) { if let c1 = ra?.colorAt(x: px, y: py), let c2 = rb?.colorAt(x: px, y: py), abs(c1.redComponent - c2.redComponent) > 0.2 { diff += 1 } } }
                    if diff > 10 { same = false }
                }
            }
            let mb = { (d: Data?) in (d?.count ?? 0) / 1_000_000 }
            let stampKept = re?.page(at: 0)?.annotations.contains(where: ImageStamp.isImageStamp) ?? false
            check(re?.pageCount == 256 && stampKept && same && mb(withStamp) < 70 && stampTime < 20,
                  "256 ページの TIFF にスタンプを置いて保存 (\(re?.pageCount ?? 0) ページ、\(mb(withStamp)) MB・\(String(format: "%.1f", stampTime)) 秒、スタンプなし \(mb(plain)) MB・\(String(format: "%.1f", plainTime)) 秒、ページの見た目 \(same ? "同じ" : "違う"))")
        }
    }

    /// レビューで見つかった不具合の確認
    static func reviewFixTests(outDir: URL) {
        // フォームとページラベルのある PDF に画像スタンプを置いて保存しても、フォームとページラベルが残る
        var out = Data()
        var offs: [Int] = []
        func a(_ s: String) { out.append(s.data(using: .isoLatin1)!) }
        func b(_ n: Int) { offs.append(out.count); a("\(n) 0 obj\n") }
        a("%PDF-1.4\n")
        b(1); a("<< /Type /Catalog /Pages 2 0 R /PageLabels << /Nums [0 << /S /r >> 1 << /S /D /St 5 >>] >> /AcroForm << /Fields [5 0 R] >> >>\nendobj\n")
        b(2); a("<< /Type /Pages /Count 2 /Kids [3 0 R 4 0 R] >>\nendobj\n")
        b(3); a("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Annots [5 0 R] >>\nendobj\n")
        b(4); a("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] >>\nendobj\n")
        b(5); a("<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /V (abc) /Rect [20 250 200 270] /P 3 0 R >>\nendobj\n")
        let x = out.count
        a("xref\n0 \(offs.count + 1)\n0000000000 65535 f \n"); for o in offs { a(String(format: "%010d 00000 n \n", o)) }
        a("trailer\n<< /Size \(offs.count + 1) /Root 1 0 R >>\nstartxref\n\(x)\n%%EOF\n")
        if let form = PDFDocument(data: out), let p0 = form.page(at: 0), let img = StampRenderer.make(.approved),
           let st = ImageStamp.make(image: img, bounds: CGRect(x: 60, y: 60, width: 120, height: 76)) {
            p0.addAnnotation(st)
            let saved = Compositor.serialize(form) ?? Data()
            let raw = String(data: saved, encoding: .isoLatin1) ?? ""
            let re = PDFDocument(data: saved)
            let labels = [re?.page(at: 0)?.label ?? "", re?.page(at: 1)?.label ?? ""]
            let widget = re?.page(at: 0)?.annotations.contains { $0.type == "Widget" } ?? false
            // スタンプはページに焼き込まれて見える
            var red = 0
            if let page = re?.page(at: 0), let rep = Render.pageAsDisplayed(page, dpi: 72).tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)) {
                for x in stride(from: 60, to: 180, by: 3) { for y in stride(from: 300 - 136, to: 300 - 60, by: 3) { if let c = rep.colorAt(x: x, y: y), c.redComponent > 0.6, c.greenComponent < 0.35 { red += 1 } } }
            }
            // PDFKit の制限でフォームの設定（/AcroForm）とページラベルは残らない（置くときに知らせる）。欄とスタンプは残る
            let stampKept = re?.page(at: 0)?.annotations.contains(where: ImageStamp.isImageStamp) ?? false
            check(Compositor.hasFormOrPageLabels(form) && widget && stampKept && red > 10, "フォームのある文書でも、欄とスタンプは保存後に残る (ラベル \(labels)、AcroForm \(raw.contains("/AcroForm"))、欄 \(widget)、スタンプ \(stampKept))")
        } else { check(false, "フォームの試験 PDF") }

        // グレーの画像も白くならずに見える
        let ctx = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setFillColor(CGColor(gray: 0.2, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        let gdoc = PDFDocument(); gdoc.insert(Operations.blankPage(size: CGSize(width: 200, height: 200))!, at: 0)
        if let gimg = ctx.makeImage(), let st = ImageStamp.make(image: gimg, bounds: CGRect(x: 50, y: 50, width: 100, height: 50)) {
            gdoc.page(at: 0)?.addAnnotation(st)
            let rep = Render.pageAsDisplayed(gdoc.page(at: 0)!, dpi: 72).tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))
            let c = rep?.colorAt(x: 100, y: 125)
            check((c?.redComponent ?? 1) < 0.5, "グレーの画像を置いても白くならない (明るさ \(String(format: "%.2f", c?.redComponent ?? 1)))")
        }

        // 数でない入力は使わない（nan・inf で止まらない）
        let tf = NSTextField(string: "nan")
        let tf2 = NSTextField(string: "1e30")
        check(tf.doubleValueOrNil == nil && tf2.doubleValueOrNil == nil, "数でない・大きすぎる入力は使わない")
        // 不具合報告：引用符の中・外付けディスクの名前も伏せる
        let s = ErrorLog.sanitize("“山田商事 見積書” couldn't be opened /Volumes/Client Secret/Plans 資料.pptx")
        check(!s.contains("山田") && !s.contains("Client Secret") && !s.contains("資料"), "報告の個人情報（引用符の中・ディスク名・pptx）を伏せる (\(s))")

        // 縮尺の変更を取り消すと、文書の縮尺も戻り、やり直せる
        let mdoc = PDFStudioDocument()
        let mp = PDFDocument(); mp.insert(Operations.blankPage()!, at: 0)
        mdoc.setInitialPDF(mp)
        mdoc.makeWindowControllers()
        if let ed = (mdoc.windowControllers.first as? MainWindowController)?.editor, let page = mp.page(at: 0) {
            let m = Measure.make(kind: "distance", points: [CGPoint(x: 100, y: 100), CGPoint(x: 172, y: 100)], scale: .standard, color: .red, lineWidth: 1)
            page.addAnnotation(m.shape); page.addAnnotation(m.label)
            let m100 = MeasureScale(factor: MeasureScale.factor(ratio: 100, unit: "m"), unit: "m", label: "1:100", ratio: 100, decimals: 2)
            ed.setMeasureScale(m100, all: true)
            mdoc.undoManager?.undo()
            let afterUndo = (m.label.contents ?? "", ed.measureScale.label)
            mdoc.undoManager?.redo()
            let afterRedo = (m.label.contents ?? "", ed.measureScale.label)
            check(afterUndo == ("25.4 mm", "1:1") && afterRedo == ("2.54 m", "1:100"), "縮尺の取り消し・やり直し (\(afterUndo) → \(afterRedo))")
        }
        mdoc.updateChangeCount(.changeCleared)
        mdoc.close()
    }

    /// 縮小したときの横並び表示
    static func gridTests(doc: PDFDocument, outDir: URL) {
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        let d = PDFStudioDocument()
        d.setInitialPDF(doc)
        d.makeWindowControllers()
        d.showWindows()
        guard let wc = d.windowControllers.first as? MainWindowController, let win = wc.window else { check(false, "横並びの準備"); return }
        win.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 900), display: true)
        let ed = wc.editor
        pump(0.3)
        check(!ed.isShowingGrid, "ページ全体を表示では横並びにしない")
        ed.autoScales = false
        ed.scaleFactor = 1
        pump(0.2)
        check(!ed.isShowingGrid, "100% では横並びにしない")
        ed.scaleFactor = 0.3
        pump(0.6)
        check(ed.isShowingGrid, "縮小すると横並び表示になる (倍率 \(String(format: "%.2f", ed.scaleFactor)))")
        if let g = ed.grid, let rep = g.bitmapImageRepForCachingDisplay(in: g.bounds) {
            g.cacheDisplay(in: g.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("grid.png"))
        }
        // テンキーの ＋ で拡大すると元に戻る
        for _ in 0..<8 {
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.numericPad], timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                     characters: "+", charactersIgnoringModifiers: "+", isARepeat: false, keyCode: 69)!
            ed.keyDown(with: e)
        }
        pump(0.3)
        check(!ed.isShowingGrid, "拡大すると元の表示に戻る (倍率 \(String(format: "%.2f", ed.scaleFactor)))")
        ed.scaleFactor = 0.3
        pump(0.3)
        ed.leaveGrid(at: 3)
        pump(0.3)
        let cur = ed.currentPage.flatMap { doc.index(for: $0) } ?? -1
        check(!ed.isShowingGrid && cur == 3 && ed.scaleFactor > 0.8, "横並びでページを選ぶと、そのページを幅に合わせて表示 (ページ \(cur + 1))")
        d.updateChangeCount(.changeCleared)
        win.close()
    }

    /// 一括処理（ファイルをまたいだベイツ番号・透かし・プロパティ・形式）
    static func batchTests(outDir: URL) {
        let fm = FileManager.default
        let src = outDir.appendingPathComponent("batch-src"), dst = outDir.appendingPathComponent("batch-out")
        for d in [src, dst] { try? fm.removeItem(at: d); try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
        var urls: [URL] = []
        for (k, pages) in [2, 3].enumerated() {
            let body = (1...pages).map { "Batch file \(k) page \($0)\n" + String(repeating: "line\n", count: 70) }.joined()
            if let d = Operations.paginate(NSAttributedString(string: body, attributes: [.font: NSFont.systemFont(ofSize: 12)])) {
                let u = src.appendingPathComponent("doc\(k).pdf")
                d.write(to: u)
                urls.append(u)
            }
        }
        urls.append(fixtures.appendingPathComponent("multipage.tif"))
        let broken = src.appendingPathComponent("broken.pdf")
        try? Data("not a pdf".utf8).write(to: broken)
        urls.append(broken)
        var o = Batch.Options()
        var w = Operations.WatermarkOptions(); w.text = "BATCHMARK"
        o.watermark = w
        o.bates = ("ABC", 1, 6)
        o.title = "Batch Title"
        o.suffix = "_out"
        let r = Batch.run(urls, o, to: dst)
        let outs = r.done.compactMap { PDFDocument(url: $0) }
        let texts = outs.map { $0.string ?? "" }
        let pageCounts = outs.map(\.pageCount)
        check(r.done.count == 3 && r.failed.count == 1 && r.failed[0].0 == "broken.pdf", "一括処理：3 件保存・壊れたファイルは知らせる (保存 \(r.done.count)、失敗 \(r.failed.map(\.0)))")
        // 各ファイルの最初のベイツ番号は、前のファイルまでのページ数 + 1
        var firstExpected: [String] = []
        var n = 1
        for c in pageCounts { firstExpected.append(String(format: "ABC%06d", n)); n += c }
        let lastBates = String(format: "ABC%06d", n - 1)
        let firsts = outs.map { $0.page(at: 0)?.string ?? "" }
        check(texts.count == 3 && zip(firsts, firstExpected).allSatisfy { $0.contains($1) } && texts[2].contains(lastBates) && texts.allSatisfy { $0.contains("BATCHMARK") },
              "ベイツ番号がファイルをまたいで続き、透かしが入る (ページ数 \(pageCounts)、各先頭 \(firstExpected)、最後 \(lastBates)、透かし \(texts.map { $0.contains("BATCHMARK") }))")
        check(outs.first.flatMap { $0.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String } == "Batch Title", "一括処理でタイトルを設定")
        var t = Batch.Options()
        t.output = .txt
        t.suffix = "_txt"
        let rt = Batch.run(Array(urls.prefix(1)), t, to: dst)
        let txt = rt.done.first.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        check(rt.done.first?.pathExtension == "txt" && txt.contains("Batch file 0"), "一括処理でテキストに書き出す")
    }

    /// 不具合の記録と報告（個人情報を伏せる、URL に収まる）
    static func errorLogTests(outDir: URL) {
        ErrorLog.isSelftest = true
        ErrorLog.overrideURL = outDir.appendingPathComponent("errors-test.log")
        try? FileManager.default.removeItem(at: ErrorLog.overrideURL!)
        let home = NSHomeDirectory()
        let s = ErrorLog.sanitize("\(home)/Documents/見積書 2026.pdf を開けません user@example.com scan.tif /Users/someone/x")
        check(!s.contains(home) && !s.contains("見積書") && !s.contains("scan.tif") && !s.contains("@example") && !s.contains("someone") && s.contains("<path>.pdf"), "ログの個人情報を伏せる (\(s))")
        for k in 0..<30 { ErrorLog.record("test", "エラー \(k) " + String(repeating: "x", count: 400), prompt: false) }
        let body = ErrorLog.buildBody()
        let url = ErrorLog.reportURL()?.absoluteString ?? ""
        check(body.count <= ErrorLog.maxBody && body.contains("エラー 29") && !body.contains("エラー 0 ") && url.contains("issues/new") && !url.contains(NSUserName()),
              "報告の下書きは新しいエラーから入り、URL に収まる (\(body.count) 文字)")
        ErrorLog.overrideURL = outDir.appendingPathComponent("errors.log")
    }

    /// スタンプ（英語・自分で作ったスタンプ・日付などの自動入力）
    static func stampTests() {
        check(CustomStamps.english.count == 16 && CustomStamps.english.allSatisfy { StampRenderer.textStamp($0.0, color: $0.1, withDate: $0.2) != nil }, "英語のスタンプ 16 種類")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let savedName = UserDefaults.standard.string(forKey: CustomStamps.nameKey)
        UserDefaults.standard.set("山田", forKey: CustomStamps.nameKey)
        let e = CustomStamps.expand("{date} {time} {name}", now: now)
        check(e.hasPrefix(StampRenderer.dateString(now)) && e.hasSuffix("山田") && e.contains(":"), "下段の {date} {time} {name} を押すときの値にする (\(e))")
        if let savedName { UserDefaults.standard.set(savedName, forKey: CustomStamps.nameKey) } else { UserDefaults.standard.removeObject(forKey: CustomStamps.nameKey) }
        // 作ったスタンプの保存と削除（ユーザーのスタンプは元に戻す）
        let before = CustomStamps.all()
        let item = CustomStamps.Item(kind: "text", text: "テスト済", color: "#1a4dbf", sub: "{date}", file: nil, name: nil)
        CustomStamps.add(item)
        let added = CustomStamps.all().contains(item)
        let img = CustomStamps.image(item)
        CustomStamps.remove(item)
        check(added && img != nil && CustomStamps.all() == before, "作ったスタンプを保存・削除する")
    }

    /// 画面とメニューの文字が表示言語になっているか（日本語以外のとき、日本語が残っていない）
    static func uiTextTests(doc: PDFDocument, outDir: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let menu = AppDelegate().buildMainMenu()
        var texts: [String] = []
        func walk(_ m: NSMenu) {
            for i in m.items {
                // 言語の名前はそれぞれの言語のまま
                if i.title == "言語 / Language" || i.submenu?.title == "Language" { continue }
                texts.append(i.title)
                if let s = i.submenu { texts.append(s.title); walk(s) }
            }
        }
        walk(menu)
        let d = PDFStudioDocument()
        d.setInitialPDF(doc)
        d.makeWindowControllers()
        d.showWindows()
        if let win = d.windowControllers.first?.window {
            win.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 900), display: true)
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            func walkView(_ v: NSView) {
                if let t = v.toolTip { texts.append(t) }
                if let b = v as? NSButton { texts.append(b.title) }
                if let f = v as? NSTextField, !f.isEditable { texts.append(f.stringValue) }
                if let f = v as? NSTextField, let p = f.placeholderString { texts.append(p) }
                if let s = v as? NSSegmentedControl { for k in 0..<s.segmentCount { texts.append(s.label(forSegment: k) ?? ""); texts.append(s.toolTip(forSegment: k) ?? "") } }
                if let p = v as? NSPopUpButton { texts.append(contentsOf: p.itemTitles) }
                if let tv = v as? NSTableView { texts.append(contentsOf: tv.tableColumns.map { $0.title }) }
                v.subviews.forEach(walkView)
            }
            if let cv = win.contentView {
                walkView(cv)
                if let rep = cv.bitmapImageRepForCachingDisplay(in: cv.bounds) {
                    cv.cacheDisplay(in: cv.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("ui_\(I18n.lang).png"))
                }
                // 書式バー：テキスト・矩形ツールのとき
                if let wc = d.windowControllers.first as? MainWindowController {
                    for t in [Tool.text, .rect, .measureArea] {
                        wc.editor.tool = t
                        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                        walkView(cv)
                        let r = NSRect(x: 0, y: cv.bounds.height - 80, width: cv.bounds.width, height: 80)
                        if let rep = cv.bitmapImageRepForCachingDisplay(in: r) {
                            cv.cacheDisplay(in: r, to: rep)
                            try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("formatbar_\(t.rawValue)_\(I18n.lang).png"))
                        }
                    }
                    wc.editor.tool = .select
                }
            }
            win.close()
        }
        let jp = Set(texts.filter { I18n.hasJapanese($0) && !$0.contains("PDF Studio のテスト") })
        if I18n.lang == "ja" {
            check(texts.contains("ファイル"), "日本語の画面（\(texts.count) 個の文字）")
        } else {
            check(jp.isEmpty, "画面とメニューが表示言語になっている（\(I18n.lang)、\(texts.count) 個の文字、日本語のまま: \(jp.sorted().prefix(10).joined(separator: " / "))）")
        }
    }

    static func savePNG(_ page: PDFPage, _ url: URL) {
        let img = Render.pageAsDisplayed(page, dpi: 100)
        if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }

    /// `--snapshot <pdf> <png>`：ウィンドウを開いて画面を PNG に保存（UI 確認用）
    static func snapshot(pdf: String, png: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.mainMenu = NSMenu()
        guard let pdfDoc = PDFDocument(url: URL(fileURLWithPath: pdf)) else { print("PDF を開けません"); return }
        let d = PDFStudioDocument()
        d.setInitialPDF(pdfDoc)
        d.makeWindowControllers()
        d.showWindows()
        guard let wc = d.windowControllers.first as? MainWindowController, let win = wc.window else { return }
        win.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 900), display: true)
        wc.editor.tool = .highlight
        if let p = pdfDoc.page(at: 0), let a = p.annotations.first(where: { $0.type == "FreeText" }) {
            wc.editor.tool = .select
            wc.editor.selectAnnotation(a)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        if let view = win.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: png))
        }
        print("snapshot: \(png)")
    }
}
