import AppKit

final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    static let dimensions = NSSize(width: 440, height: 36)
    static func dimensions(for count:Int)->NSSize { NSSize(width:224+108*count,height:36) }
    init() {
        super.init(contentRect: NSRect(origin:.zero, size:Self.dimensions), styleMask:[.borderless, .nonactivatingPanel], backing:.buffered, defer:false)
        isOpaque = false
        backgroundColor = .clear
        // The compositor shadow for a borderless window can be rectangular.
        // A HUD needs zero-alpha corners, including outside its capsule.
        hasShadow = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        animationBehavior = .none
        title = "浮光监控"
    }
}

private func rgb(_ value: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed:CGFloat(value >> 16 & 255)/255, green:CGFloat(value >> 8 & 255)/255, blue:CGFloat(value & 255)/255, alpha:alpha)
}

final class Strip: NSView {
    var prices = PriceState()
    var assets = AssetSpec.defaults
    var iconStore: IconStore?
    var cpu: Double?
    var gpu: Double?
    var ram: RAM?
    var contextMenu: NSMenu?
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    override func rightMouseDown(with event: NSEvent) {
        if let contextMenu = contextMenu { NSMenu.popUpContextMenu(contextMenu, with:event, for:self) }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor:.openHand) }
    private static let number: NumberFormatter = {
        let n = NumberFormatter(); n.locale = Locale(identifier:"en_US_POSIX"); n.numberStyle = .decimal
        n.usesGroupingSeparator = true; n.minimumFractionDigits = 2; n.maximumFractionDigits = 2
        return n
    }()
    func fmt(_ n: Double?,decimals:Int?=nil) -> String {
        guard let n=n else{return "—"}
        if n < 0.000001 { return String(format:"%.6g",n) }
        let digits=decimals ?? (n<0.01 ? 8:n<1 ? 6:n<10 ? 4:n<100 ? 3:2)
        Self.number.maximumFractionDigits=max(2,min(12,digits))
        Self.number.minimumFractionDigits=2
        return Self.number.string(from:NSNumber(value:n)) ?? "—"
    }
    func pct(_ n: Double?) -> String { n.map { String(format:"%.0f%%", $0) } ?? "—" }
    private let fg = rgb(0xF8F9FE), muted = rgb(0xC2C7D2), up = rgb(0x9CE1BC), down = rgb(0xFFA6A3)
    private func label(_ s: String, x: CGFloat, w: CGFloat, size: CGFloat, color: NSColor, weight: NSFont.Weight, mono: Bool = false, align: NSTextAlignment = .left) {
        let p = NSMutableParagraphStyle(); p.alignment = align; p.lineBreakMode = .byClipping
        let font = mono ? NSFont.monospacedDigitSystemFont(ofSize:size, weight:weight) : NSFont.systemFont(ofSize:size, weight:weight)
        let h = ceil(font.ascender - font.descender + font.leading)
        (s as NSString).draw(in:NSRect(x:x, y:floor((bounds.height-h)/2), width:w, height:h+2),
                              withAttributes:[.font:font, .foregroundColor:color, .paragraphStyle:p])
    }
    private func displayCoin(_ asset:AssetSpec,at x:CGFloat) {
        let box=NSRect(x:x,y:bounds.midY-9,width:18,height:18)
        let img=iconStore?.image(for:asset)
        if let image=img{
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(ovalIn:box).addClip()
            image.draw(in:box,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
            NSGraphicsContext.restoreGraphicsState()
        }
        let price=asset.futuresPair == nil ? nil : prices.quote?.values[asset.symbol],old=prices.previous?.values[asset.symbol]
        let stale=prices.stale(asset.symbol,at:Date())
        let tone:NSColor = stale ? muted : (price != nil && old != nil && price! != old! ? (price! > old! ? up:down):fg)
        let text=fmt(price,decimals:asset.priceDecimals)+(stale && price != nil ? "*":"")
        // Complete official artwork already identifies the asset. If it is
        // missing, keep the actual ticker (including multiplier contract names)
        // rather than guessing a logo or displaying an ambiguous initial.
        let textX:CGFloat = img==nil ? x : x+22
        let textWidth:CGFloat = img==nil ? 105 : 83
        if img==nil{
            (asset.symbol as NSString).draw(in:NSRect(x:textX,y:3,width:textWidth,height:12),withAttributes:[.font:NSFont.systemFont(ofSize:9,weight:.semibold),.foregroundColor:muted])
        }
        let ns=text as NSString
        var size:CGFloat=14
        var font=NSFont.monospacedDigitSystemFont(ofSize:size,weight:.semibold)
        while ns.size(withAttributes:[.font:font]).width>textWidth && size>8 {size-=0.5;font=NSFont.monospacedDigitSystemFont(ofSize:size,weight:.semibold)}
        let h=ceil(font.ascender-font.descender+font.leading)
        let y:CGFloat=img==nil ? 14 : floor((bounds.height-h)/2)
        ns.draw(in:NSRect(x:textX,y:y,width:textWidth,height:h+3),withAttributes:[.font:font,.foregroundColor:tone])
    }
    private func metric(_ name: String,_ val:Double?,_ x:CGFloat,_ w:CGFloat) {
        label(name,x:x,w:26,size:9,color:muted,weight:.semibold)
        label(pct(val),x:x+23,w:w-23,size:12,color:fg,weight:.semibold,mono:true,align:.right)
    }
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx:0.5,dy:0.5)
        let outline = NSBezierPath(roundedRect:rect,xRadius:bounds.height/2,yRadius:bounds.height/2)
        rgb(0x101521,0.62).setFill(); outline.fill()
        NSColor.white.withAlphaComponent(0.18).setStroke(); outline.lineWidth = 1; outline.stroke()
        for (i,asset) in assets.enumerated(){displayCoin(asset,at:12+108*CGFloat(i))}
        let divider=CGFloat(108*assets.count)-1
        if !assets.isEmpty {
            NSColor.white.withAlphaComponent(0.22).setFill();NSBezierPath(rect:NSRect(x:divider,y:9,width:1,height:18)).fill()
        }
        metric("CPU",cpu,divider+12,58); metric("GPU",gpu,divider+83,58); metric("内存",ram?.percent,divider+154,58)
    }
    func update() {
        needsDisplay = true
        var t=assets.map{a in
            let stale=prices.stale(a.symbol,at:Date())
            guard let pair=a.futuresPair else{return "\(a.symbol) · 无可用 USDT 永续合约"}
            return "\(pair) \(fmt(prices.quote?.values[a.symbol],decimals:a.priceDecimals)) (\(a.provider))" + (stale ? " · 未更新":"")
        }.joined(separator:"\n")
        if assets.isEmpty {t="未选择币种"}
        else if let d=prices.lastSuccess {t += "\n最近成功读取："+DateFormatter.localizedString(from:d,dateStyle:.none,timeStyle:.medium)}
        t += "\nCPU " + pct(cpu) + "    GPU " + pct(gpu) + "    内存 " + pct(ram?.percent)
        if let r = ram { t += String(format:" （%.1f / %.1f GiB）",r.used / 1073741824,r.total / 1073741824) }
        t += "\n每 5 秒更新 · 拖动移动 · 右键设置"; toolTip = t
        setAccessibilityElement(true); setAccessibilityRole(.group);setAccessibilityLabel(t)
    }
}

func makeBackdrop(_ strip: Strip) -> NSView {
    let bounds = NSRect(origin:.zero, size:HUDPanel.dimensions(for:strip.assets.count))
    let back = NSVisualEffectView(frame:bounds); back.material = .hudWindow
    back.appearance = NSAppearance(named:.darkAqua); back.blendingMode = .behindWindow; back.state = .active
    // A Core Animation corner radius clips the content layer, but AppKit's
    // behind-window material is composited separately. Mask that material too.
    back.maskImage = capsuleMask(size: bounds.size)
    back.wantsLayer = true; back.layer?.cornerRadius = bounds.height/2; back.layer?.masksToBounds = true
    strip.frame = bounds; strip.autoresizingMask = [.width,.height]; back.addSubview(strip)
    return back
}

// Transparent outside the capsule, opaque inside. Same coordinates as the
// panel so the compositor cannot draw rectangular backdrop pixels in the corners.
func capsuleMask(size: NSSize) -> NSImage {
    NSImage(size:size, flipped:false) { rect in
        NSColor.white.setFill()
        NSBezierPath(roundedRect:rect,xRadius:rect.height/2,yRadius:rect.height/2).fill()
        return true
    }
}
