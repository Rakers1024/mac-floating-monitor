import AppKit

final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var panel: HUDPanel!
    let strip = Strip()
    let feed = PublicFeed()
    var previous: Ticks?
    var timer: Timer?
    var requesting = false
    let menu = NSMenu()
    var opacityItems:[NSMenuItem] = []
    var menuMetricItems: [MenuMetric:NSMenuItem] = [:]
    var visibilityItem: NSMenuItem!
    let defaults: UserDefaults
    lazy var selection=AssetSelection(defaults:defaults)
    let catalog=AssetCatalog()
    let icons=IconStore()
    var settings:AssetSettings?
    let metricMenu=NSMenu()
    lazy var menuBar = MenuBarDisplay(defaults:defaults,assets:selection.assets)
    init(defaults:UserDefaults = .standard) { self.defaults = defaults; super.init() }
    func applicationDidFinishLaunching(_ note: Notification) {
        panel = HUDPanel()
        strip.assets=selection.assets;strip.iconStore=icons
        panel.setContentSize(HUDPanel.dimensions(for:strip.assets.count))
        panel.contentView = makeBackdrop(strip)
        makeMenu(); strip.contextMenu = menu
        icons.load(strip.assets){[weak self] in self?.strip.needsDisplay=true}
        catalog.load{[weak self] list,_ in
            guard let self=self else{return}
            if self.selection.enrich(with:list,marketVerified:self.catalog.marketVerified){self.assetsChanged()}
        }
        if let o = defaults.object(forKey:"opacity") as? Double { applyOpacity(o) } else { applyOpacity(0.87) }
        if let raw = defaults.string(forKey:"origin") {
            panel.setFrameOrigin(NSPointFromString(raw))
            if !NSScreen.screens.contains(where:{ $0.visibleFrame.contains(panel.frame) }) { resetPosition() }
        } else { resetPosition() }
        panel.delegate = self; panel.orderFrontRegardless()
        syncMenuBar()
        NotificationCenter.default.addObserver(self,selector:#selector(screenChanged),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(woke),name:NSWorkspace.didWakeNotification,object:nil)
        tick()
        let t = Timer(timeInterval:Config.interval,repeats:true){ [weak self] _ in self?.tick() }
        t.tolerance = 0.3; RunLoop.main.add(t,forMode:.common);timer = t
    }
    func item(_ name:String,_ action:Selector,_ menu:NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title:name,action:action,keyEquivalent:"");item.target = self;menu.addItem(item);return item
    }
    func makeMenu() {
        menu.autoenablesItems = false
        menu.addItem(withTitle:"浮光监控 · 每 5 秒更新", action:nil,keyEquivalent:"").isEnabled = false
        menu.addItem(.separator())
        visibilityItem = item("显示 / 隐藏悬浮条",#selector(toggle),menu)
        _ = item("移回屏幕右上角",#selector(resetPosition),menu)
        _ = item("管理币种…",#selector(openAssets),menu)
        let metricParent = NSMenuItem(title:"菜单栏显示",action:nil,keyEquivalent:"")
        metricMenu.autoenablesItems = false
        rebuildMetricMenu()
        menu.addItem(metricParent); menu.setSubmenu(metricMenu,for:metricParent)
        let alpha = NSMenuItem(title:"不透明度",action:nil,keyEquivalent:"");let sub=NSMenu()
        for n in [65,75,87,100] {
            let opt = item("\(n)%",#selector(choseOpacity(_:)),sub);opt.tag=n;opacityItems.append(opt)
        }
        menu.addItem(alpha);menu.setSubmenu(sub,for:alpha); menu.addItem(.separator())
        _ = item("退出浮光监控",#selector(quit),menu)
    }
    func rebuildMetricMenu(){
        metricMenu.removeAllItems();menuMetricItems.removeAll()
        for (index,metric) in menuBar.available.enumerated(){
            let opt=item(metric.label,#selector(toggleMenuMetric(_:)),metricMenu);opt.tag=index;menuMetricItems[metric]=opt
        }
        metricMenu.addItem(.separator())
        _=item("全部开启",#selector(enableAllMenuMetrics),metricMenu)
        _=item("全部关闭",#selector(disableAllMenuMetrics),metricMenu)
    }
    @objc func openAssets(){
        if settings==nil {settings=AssetSettings(selection:selection,catalog:catalog){[weak self] in self?.assetsChanged()}}
        settings?.open()
    }
    func assetsChanged(){
        let oldSize=panel.frame.size
        let oldAssets=strip.assets
        strip.assets=selection.assets
        let after=Dictionary(uniqueKeysWithValues:strip.assets.map{($0.symbol,$0)})
        let changed=Set(oldAssets.filter{a in
            guard let n=after[a.symbol] else{return true}
            return a.futuresPair != n.futuresPair
        }.map(\.symbol))
        strip.prices.forget(changed)
        let size=HUDPanel.dimensions(for:strip.assets.count)
        if size != oldSize{
            let origin=panel.frame.origin;panel.setFrame(NSRect(origin:origin,size:size),display:true)
            if let back=panel.contentView as? NSVisualEffectView{
                back.maskImage=capsuleMask(size:size)
                back.layer?.cornerRadius=size.height/2
            }
            if let screen=panel.screen ?? NSScreen.main {
                let r=screen.visibleFrame
                let x=max(r.minX,min(origin.x,r.maxX-size.width))
                let y=max(r.minY,min(origin.y,r.maxY-size.height))
                panel.setFrameOrigin(NSPoint(x:x,y:y))
            }
        }
        icons.load(strip.assets){[weak self] in self?.strip.needsDisplay=true}
        menuBar.updateAvailable(strip.assets);rebuildMetricMenu()
        strip.update();syncMenuBar()
    }
    func applyOpacity(_ v:Double) { let a=min(1,max(0.65,v));panel.alphaValue = a; for i in opacityItems { i.state = i.tag == Int((a*100).rounded()) ? .on : .off } }
    @objc func choseOpacity(_ i:NSMenuItem) { let a=Double(i.tag)/100;applyOpacity(a);defaults.set(a,forKey:"opacity") }
    // The permanent menu-bar entry keeps settings accessible even when the
    // floating window is hidden and every metric is unchecked.
    func syncMenuBar() {
        for (metric, item) in menuMetricItems { item.state = menuBar.selected.contains(metric) ? .on : .off }
        visibilityItem.title = panel.isVisible ? "隐藏悬浮条" : "显示悬浮条"
        visibilityItem.isEnabled = true
        menuBar.update(from:strip,menu:menu)
    }
    @objc func toggleMenuMetric(_ sender:NSMenuItem) {
        guard menuBar.available.indices.contains(sender.tag) else { return }
        menuBar.toggle(menuBar.available[sender.tag]); syncMenuBar()
    }
    @objc func enableAllMenuMetrics() { menuBar.set(Set(menuBar.available)); syncMenuBar() }
    @objc func disableAllMenuMetrics() { menuBar.set([]); syncMenuBar() }
    @objc func toggle() {
        if panel.isVisible { panel.orderOut(nil) }
        else { panel.orderFrontRegardless() }
        syncMenuBar()
    }
    @objc func resetPosition() {
        guard let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        let size = HUDPanel.dimensions(for:strip.assets.count)
        panel.setFrameOrigin(NSPoint(x:max(visible.minX,visible.maxX-size.width-14),y:max(visible.minY,visible.maxY-size.height-12)))
    }
    @objc func screenChanged() { if !NSScreen.screens.contains(where:{$0.visibleFrame.contains(panel.frame)}) {resetPosition()} }
    @objc func woke() { previous=nil;tick() }
    @objc func quit() { NSApp.terminate(nil) }
    func windowDidMove(_ n:Notification) { defaults.set(NSStringFromPoint(panel.frame.origin),forKey:"origin") }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows f:Bool)->Bool { panel.orderFrontRegardless();syncMenuBar();return false }
    func tick() {
        if let v=Ticks.read(){strip.cpu=previous.flatMap{v.load(since:$0)};previous=v}else{strip.cpu=nil;previous=nil}
        strip.gpu=gpuLoad();strip.ram=RAM.read();strip.update()
        menuBar.update(from:strip,menu:menu)
        guard !requesting else{return};requesting=true
        let requested=strip.assets.filter{$0.futuresPair != nil}
        let symbols=Set(requested.map(\.symbol))
        guard !symbols.isEmpty else{requesting=false;return}
        feed.fetch(assets:requested) { [weak self] result in
            guard let self=self else{return};self.requesting=false
            let still=Set(self.strip.assets.filter{ current in
                requested.contains{ $0.symbol==current.symbol && $0.futuresPair==current.futuresPair }
            }.map(\.symbol)).intersection(symbols)
            switch result {
            case .success(let q):self.strip.prices.received(Quote(values:q.values.filter{still.contains($0.key)}),at:Date(),requested:still)
            case .failure:self.strip.prices.failure(still)
            }
            self.strip.update()
            self.menuBar.update(from:self.strip,menu:self.menu)
        }
    }
}

func selfTest() {
    var count=0
    func test(_ value:@autoclosure ()->Bool,_ name:String){ guard value() else{fputs("FAIL: \(name)\n",stderr);exit(1)};print("PASS \(name)");count += 1 }
    let zero=Ticks(user:0,system:0,idle:0,nice:0)
    test(Ticks(user:20,system:20,idle:60,nice:0).load(since:zero)==40,"CPU delta")
    test(zero.load(since:zero)==nil,"empty CPU sample")
    test(Ticks(user:2,system:0,idle:3,nice:0).load(since:Ticks(user:UInt32.max,system:0,idle:0,nice:0))==50,"CPU wraparound")
    test(RAM(used:5,total:20).percent==25,"RAM percent")
    let json=Data(#"[{"symbol":"BTCUSDT","price":"100.5"},{"symbol":"ETHUSDT","price":"20"}]"#.utf8)
    let q=(try? Quote.parse(json));test(q==Quote(btc:100.5,eth:20),"decode pair")
    test((try? Quote.parse(Data(#"{"error":["limit"],"result":{}}"#.utf8)))==nil,"reject feed errors")
    test((try? Quote.parse(Data(#"[{"symbol":"ETHUSDT","price":"1"}]"#.utf8)))==nil,"reject partial quote")
    var s=PriceState();let d=Date();s.received(q!,at:d);test(!s.stale(at:d.addingTimeInterval(5)) && s.stale(at:d.addingTimeInterval(16)),"freshness")
    s.failed=true;test(s.stale(at:d) && s.quote==q,"retain last good quote")
    test(Config.interval==5,"five second clock")
    _=NSApplication.shared;let panel=HUDPanel();let view=Strip();panel.contentView=makeBackdrop(view)
    test(panel.collectionBehavior.contains([.canJoinAllSpaces,.fullScreenAuxiliary]),"Spaces and fullscreen flags")
    test(panel.level == .floating && !panel.hidesOnDeactivate && !panel.canBecomeKey,"foreground without stealing focus")
    test(view.mouseDownCanMoveWindow && panel.isMovableByWindowBackground,"draggable")
    test(view.bounds.size == HUDPanel.dimensions && view.bounds.height==36,"one compact strip")
    test(!panel.isOpaque && panel.backgroundColor == .clear && !panel.hasShadow,"transparent window without rectangular shadow")
    guard let back = panel.contentView as? NSVisualEffectView,
          let data = back.maskImage?.tiffRepresentation,
          let mask = NSBitmapImageRep(data: data) else { fputs("FAIL: material mask not rendered\n", stderr); exit(1) }
    let corners = [(0,0), (mask.pixelsWide-1,0), (0,mask.pixelsHigh-1), (mask.pixelsWide-1,mask.pixelsHigh-1)]
    test(corners.allSatisfy { (mask.colorAt(x:$0.0,y:$0.1)?.alphaComponent ?? 1) < 0.01 },"four transparent material-mask corners")
    test((mask.colorAt(x:mask.pixelsWide/2,y:mask.pixelsHigh/2)?.alphaComponent ?? 0) > 0.99,"material mask preserves capsule center")
    // Check preferences in a disposable domain; never modify the user's settings.
    let domain = "local.floatmonitor.test." + UUID().uuidString
    guard let prefs = UserDefaults(suiteName:domain) else { exit(1) }
    defer { prefs.removePersistentDomain(forName:domain) }
    let bar = MenuBarDisplay(defaults:prefs)
    let testMenu = NSMenu()
    test(bar.selected == [.btc] && bar.status == nil,"BTC by default before creating status item")
    view.prices.received(Quote(btc:12345.67,eth:890.12),at:Date());view.cpu=45;view.gpu=12;view.ram=RAM(used:3,total:4);view.update()
    for metric in MenuMetric.allCases {
        bar.set([metric]);bar.update(from:view,menu:testMenu)
        test(bar.status?.button?.title.hasPrefix(metric.label + " ") == true && !bar.text(from:view).contains("·"),"single independent \(metric.label) item")
        test(MenuBarDisplay(defaults:prefs).selected == [metric],"persist \(metric.label) choice")
    }
    bar.set([.btc,.cpu]);bar.update(from:view,menu:testMenu)
    let oldItem = bar.status
    test(bar.status?.button?.title == "BTC 12,345.67  ·  CPU 45%","native status item combined title")
    test(bar.status?.menu === testMenu,"native settings menu attached")
    view.cpu=71;view.prices.received(Quote(btc:12346.01,eth:890.12),at:Date());view.update()
    bar.update(from:view,menu:testMenu)
    test(bar.status === oldItem && bar.status?.button?.title == "BTC 12,346.01  ·  CPU 71%","same item live text update")
    view.prices.failed=true
    test(bar.text(from:view).contains("12,346.01*"),"menu bar stale-price marker")
    bar.toggle(.cpu);bar.update(from:view,menu:testMenu)
    test(bar.status === oldItem && bar.selected == [.btc] && !(bar.status?.button?.title.contains("CPU") ?? true),"deselect one without duplication")
    bar.toggle(.btc);bar.update(from:view,menu:testMenu)
    test(bar.status === oldItem && bar.status?.button?.image != nil && bar.status?.button?.title=="" && MenuBarDisplay(defaults:prefs).selected.isEmpty,"last metric keeps discoverable icon and persists explicit off")
    bar.set(Set(MenuMetric.allCases));bar.update(from:view,menu:testMenu)
    test(MenuMetric.allCases.allSatisfy { bar.status?.button?.title.contains($0.label + " ") == true },"all five categories in one native item")
    bar.set([]);bar.update(from:view,menu:testMenu)
    test(bar.status === oldItem && bar.status?.isVisible==true && bar.status?.menu === testMenu && bar.status?.button?.image != nil,"all off keeps same visible native status item and menu")

    let controller = Controller(defaults:prefs)
    controller.panel = HUDPanel()
    controller.makeMenu()
    // Click the exact NSMenuItem action through the same handler as the UI.
    let btcItem = controller.menuMetricItems[.btc]!
    controller.toggleMenuMetric(btcItem)
    test(btcItem.state == .on && controller.menuBar.status != nil && controller.visibilityItem.isEnabled,"menu checks a clicked metric and enables hide")
    let gpuItem = controller.menuMetricItems[.gpu]!
    controller.toggleMenuMetric(gpuItem)
    test(gpuItem.state == .on && controller.menuBar.selected == [.btc,.gpu],"menu checks a second independent metric")
    controller.toggleMenuMetric(btcItem)
    test(btcItem.state == .off && gpuItem.state == .on && controller.menuBar.selected == [.gpu],"menu deselects only clicked metric")
    controller.disableAllMenuMetrics()
    test(controller.menuMetricItems.values.allSatisfy{$0.state == .off} && controller.menuBar.status?.isVisible==true && controller.visibilityItem.isEnabled,"all off keeps visible menu settings and allows floating toggle")
    let legacyDomain=domain+".legacyMenu";let legacyPrefs=UserDefaults(suiteName:legacyDomain)!
    defer{legacyPrefs.removePersistentDomain(forName:legacyDomain)}
    legacyPrefs.set([String](),forKey:MenuBarDisplay.selectionKey)
    let migratedBar=MenuBarDisplay(defaults:legacyPrefs)
    test(migratedBar.selected==[.btc],"old all-off default migrates once to BTC")
    migratedBar.set([])
    test(MenuBarDisplay(defaults:legacyPrefs).selected.isEmpty,"explicit disable-all survives relaunch")
    let noBtcDomain=domain+".noBtc";let noBtcPrefs=UserDefaults(suiteName:noBtcDomain)!
    defer{noBtcPrefs.removePersistentDomain(forName:noBtcDomain)}
    test(MenuBarDisplay(defaults:noBtcPrefs,assets:[AssetSpec.defaults[1]]).selected==[.eth],"first selected contract defaults when BTC absent")
    controller.panel.orderOut(nil)
    // Dynamic catalog, disk preference ordering and menu migration.
    let assetDomain=domain+".assets"
    let assetPrefs=UserDefaults(suiteName:assetDomain)!
    defer{assetPrefs.removePersistentDomain(forName:assetDomain)}
    let sel=AssetSelection(defaults:assetPrefs)
    test(sel.assets.map(\.symbol)==["BTC","ETH"],"default BTC then ETH")
    let sol=AssetSpec(symbol:"SOL",name:"Solana",logoURL:nil,futuresPair:"SOLUSDT")
    let bnb=AssetSpec(symbol:"BNB",name:"BNB",logoURL:nil,futuresPair:"BNBUSDT")
    test(sel.add(sol) && sel.add(bnb) && !sel.add(sol),"add supported assets and no duplicate")
    test(sel.move(from:3,by:-1) && AssetSelection(defaults:assetPrefs).assets.map(\.symbol)==["BTC","ETH","BNB","SOL"],"reordered selection persistence")
    sel.remove(at:1)
    test(AssetSelection(defaults:assetPrefs).assets.map(\.symbol)==["BTC","BNB","SOL"],"remove persists selection")
    let binanceData=Data(#"[{"symbol":"BNBUSDT","price":"123.45"}]"#.utf8)
    test((try? Quote.parseFutures(binanceData,assets:[bnb]))==["BNB":123.45],"public USDT perpetual price parsing")
    view.assets=sel.assets;view.prices.received(Quote(values:["BTC":10000,"BNB":123.45,"SOL":6]),at:Date());view.update()
    let dynamicBar=MenuBarDisplay(defaults:assetPrefs,assets:sel.assets)
    dynamicBar.set([.coin("SOL"),.coin("BNB"),.cpu])
    test(dynamicBar.text(from:view).hasPrefix("BNB 123.45  ·  SOL 6.00"),"dynamic menu follows order without redundant quote text")
    dynamicBar.updateAvailable([sol]);test(dynamicBar.selected==[.coin("SOL"),.cpu],"remove asset clears its menu toggle")
    assetPrefs.set(["btc","eth","cpu"],forKey:MenuBarDisplay.selectionKey)
    test(MenuBarDisplay(defaults:assetPrefs).selected==[.btc,.eth,.cpu],"existing menu choice migration")
    test(HUDPanel.dimensions(for:2)==HUDPanel.dimensions && HUDPanel.dimensions(for:4).width>HUDPanel.dimensions.width,"responsive panel width")
    test(AssetSpec.trustedLogo("https://bin.bnbstatic.com/test.png") != nil && AssetSpec.trustedLogo("https://other.example/test.png")==nil,"only official logo hosts")
    let futuresCatalog=Data(#"{"symbols":[{"symbol":"1000SHIBUSDT","status":"TRADING","baseAsset":"1000SHIB","quoteAsset":"USDT","marginAsset":"USDT","contractType":"PERPETUAL","filters":[{"filterType":"PRICE_FILTER","tickSize":"0.00000100"}]},{"symbol":"BTCUSDC","status":"TRADING","baseAsset":"BTC","quoteAsset":"USDC","marginAsset":"USDC","contractType":"PERPETUAL"},{"symbol":"ETHUSDT","status":"SETTLING","baseAsset":"ETH","quoteAsset":"USDT","marginAsset":"USDT","contractType":"PERPETUAL"},{"symbol":"SOLUSDT_2501","status":"TRADING","baseAsset":"SOL","quoteAsset":"USDT","marginAsset":"USDT","contractType":"CURRENT_QUARTER"}]}"#.utf8)
    let logoCatalog=Data(#"{"data":[{"assetCode":"SHIB","assetName":"Shiba Inu","logoUrl":"https://bin.bnbstatic.com/shib.png"}]}"#.utf8)
    let filtered=AssetCatalog.merge(logos:logoCatalog,markets:futuresCatalog)!
    test(filtered.count==1 && filtered[0].symbol=="1000SHIB" && filtered[0].futuresPair=="1000SHIBUSDT" && filtered[0].logoURL?.host=="bin.bnbstatic.com" && filtered[0].priceDecimals==6,"active USDT perpetual only; multiplier contract retains exact price unit and underlying icon")
    let multiplierPrice=Data(#"[{"symbol":"1000SHIBUSDT","price":"0.003263"},{"symbol":"SHIBUSDT","price":"0.000003263"}]"#.utf8)
    test((try? Quote.parseFutures(multiplierPrice,assets:filtered))==["1000SHIB":0.003263],"multiplier price not rescaled or replaced")
    test(view.fmt(0.003263,decimals:filtered[0].priceDecimals)=="0.003263","small contract displays all exchange tick decimals")
    let oldDomain=domain+".legacy";let oldPrefs=UserDefaults(suiteName:oldDomain)!
    defer{oldPrefs.removePersistentDomain(forName:oldDomain)}
    oldPrefs.set(Data(#"[{"symbol":"ETH","name":"Ethereum","krakenPair":"ETHUSD","binancePair":"ETHUSDT"},{"symbol":"OLD","name":"Legacy","krakenPair":"OLDUSD"}]"#.utf8),forKey:AssetSelection.key)
    let migrated=AssetSelection(defaults:oldPrefs)
    test(migrated.assets.map(\.symbol)==["ETH","OLD"] && migrated.assets[0].futuresPair=="ETHUSDT" && migrated.assets[1].futuresPair==nil,"preserve old ordering, never migrate unsupported to spot or USD")
    test(migrated.enrich(with:filtered,marketVerified:true) && migrated.assets.allSatisfy{$0.futuresPair==nil},"inactive selected contracts remain visible but unavailable")
    test(AssetSelection(defaults:oldPrefs).assets.allSatisfy{$0.futuresPair==nil},"inactive contracts stay unavailable after restart")
    print("\(count) checks passed")
}

func diagnose(snapshot:String?, verifyMenuBar: Bool) {
    let app=NSApplication.shared;app.setActivationPolicy(.accessory)
    let panel=HUDPanel();let strip=Strip();panel.contentView=makeBackdrop(strip)
    let feed=PublicFeed();var result:Result<Quote,Error>?
    let testDomain = "local.floatmonitor.diagnose." + UUID().uuidString
    let menuPrefs = verifyMenuBar ? UserDefaults(suiteName:testDomain) : nil
    let bar = menuPrefs.map { MenuBarDisplay(defaults:$0) }
    let testMenu=NSMenu()
    bar?.set(Set(MenuMetric.allCases)); strip.update();bar?.update(from:strip,menu:testMenu)
    let initialTitle=bar?.status?.button?.title
    let originalItem=bar?.status
    defer { bar?.remove(); menuPrefs?.removePersistentDomain(forName:testDomain) }
    let initial=Ticks.read();let start=Date()
    feed.fetch{result=$0}
    while Date().timeIntervalSince(start)<Config.interval { RunLoop.main.run(until:Date().addingTimeInterval(0.05)) }
    if let a=initial,let b=Ticks.read(){strip.cpu=b.load(since:a)}
    strip.gpu=gpuLoad();strip.ram=RAM.read()
    if case .success(let q)?=result {strip.prices.received(q,at:Date())}
    else {strip.prices.failed=true;if case .failure(let err)?=result{print("quote error: \(err.localizedDescription)")}}
    strip.update();print(strip.toolTip ?? "")
    if let bar=bar {
        bar.update(from:strip,menu:testMenu)
        guard let title=bar.status?.button?.title, initialTitle != title, bar.status === originalItem,
              title == bar.text(from:strip) else { fputs("FAIL: live menu title update\\n", stderr); exit(1) }
        print("MENU LIVE: "+title)
        bar.set([]);bar.update(from:strip,menu:testMenu)
        guard bar.status === originalItem,bar.status?.isVisible==true,bar.status?.button?.image != nil,bar.status?.menu === testMenu else { exit(1) }
        print("MENU LIVE: all off, visible native settings icon retained")
    }
    if let path=snapshot,let rep=strip.bitmapImageRepForCachingDisplay(in:strip.bounds) {
        strip.cacheDisplay(in:strip.bounds,to:rep)
        do {guard let data=rep.representation(using:.png,properties:[:]) else{throw CocoaError(.fileWriteUnknown)}
            try data.write(to:URL(fileURLWithPath:path));print("PNG \(rep.pixelsWide)x\(rep.pixelsHigh)") }
        catch {fputs("PNG: \(error)\n",stderr);exit(1)}
    }
    if result==nil || strip.prices.quote==nil || strip.cpu==nil || strip.ram==nil {exit(2)}
}

func diagnoseAssets(cache:URL,requireDisk:Bool,snapshot:String?){
    let app=NSApplication.shared;app.setActivationPolicy(.accessory)
    func wait(_ duration:TimeInterval,_ ready:()->Bool){
        let end=Date().addingTimeInterval(duration)
        while !ready() && Date()<end {RunLoop.main.run(until:Date().addingTimeInterval(0.05))}
    }
    func check(_ ok:Bool,_ label:String){guard ok else{fputs("FAIL: \(label)\n",stderr);exit(1)};print("PASS "+label)}
    let catalog=AssetCatalog()
    var complete=false;var list:[AssetSpec]=[];var loaded=false
    catalog.load{entries,full in list=entries;loaded=full;complete=true}
    wait(24){complete}
    check(complete && loaded && list.count>50,"official live catalog: \(list.count) assets")
    let chosenSymbols=["BTC","ETH","SOL","BNB"]
    var chosen=chosenSymbols.compactMap{s in list.first{$0.symbol==s && $0.logoURL != nil}}
    if let multiplier=list.first(where:{$0.symbol=="1000SHIB"}){chosen.append(multiplier)}
    check(chosen.count>=5 && chosen.allSatisfy{$0.futuresPair?.hasSuffix("USDT")==true},"active USDT perpetuals including exact multiplier symbol")
    for a in chosen { print("ASSET \(a.symbol) \(a.provider)/\(a.currency) icon=\(a.logoURL?.host ?? "none")") }
    let icons=IconStore(directory:cache)
    icons.load(chosen){}
    let first=icons.networkRequests
    icons.load(Array(chosen.reversed())){};icons.load(chosen){}
    check(icons.networkRequests==first,"same icons not re-requested on reorder or repaint")
    if requireDisk{check(first==0,"fresh process disk cache hit, zero image requests")}
    wait(15){chosen.allSatisfy{icons.image(for:$0) != nil}}
    check(chosen.allSatisfy{icons.image(for:$0) != nil},"official Binance CDN image decode")
    let store2=IconStore(directory:cache);store2.load(chosen){}
    check(store2.networkRequests==0 && chosen.allSatisfy{store2.image(for:$0) != nil},"new cache instance reads disk")
    let missing=AssetSpec(symbol:"NOLOGO",name:"Fixture",logoURL:nil,futuresPair:"NOLOGOUSDT")
    store2.load([missing]){};check(store2.image(for:missing)==nil && store2.networkRequests==0,"missing icon falls back to symbol without network")
    let strip=Strip();strip.assets=chosen;strip.iconStore=store2
    let panel=HUDPanel();panel.setContentSize(HUDPanel.dimensions(for:chosen.count));panel.contentView=makeBackdrop(strip)
    let feed=PublicFeed();var result:Result<Quote,Error>?
    let initial=Ticks.read();let now=Date()
    var parity=false
    feed.fetch(assets:chosen,audit:{ data,quote in
        let raw=(try? JSONSerialization.jsonObject(with:data)) as? [[String:Any]] ?? []
        let prices=Dictionary(raw.compactMap{ row -> (String,String)? in
            guard let symbol=row["symbol"] as? String,let price=row["price"] as? String else{return nil};return (symbol,price)
        },uniquingKeysWith:{a,_ in a})
        parity=chosen.allSatisfy{a in
            guard let pair=a.futuresPair,let text=prices[pair],let value=Double(text),quote.values[a.symbol]==value else{return false}
            print("PARITY \(pair) official raw price=\(text), parsed=\(value)")
            return true
        }
    }){result=$0}
    wait(Config.interval){Date().timeIntervalSince(now)>=Config.interval}
    if let a=initial,let b=Ticks.read(){strip.cpu=b.load(since:a)}
    strip.gpu=gpuLoad();strip.ram=RAM.read()
    if case .success(let q)?=result{strip.prices.received(q,at:Date(),requested:Set(chosen.map(\.symbol)))}
    check(chosen.allSatisfy{strip.prices.quote?.values[$0.symbol] != nil},"actual USDT perpetual five-second quote and metrics")
    check(parity,"every parsed contract price exactly matches the same official response")
    strip.update();print(strip.toolTip ?? "")
    store2.load(chosen){};check(store2.networkRequests==0,"five-second refresh has zero logo requests")
    if let path=snapshot,let rep=strip.bitmapImageRepForCachingDisplay(in:strip.bounds){
        strip.cacheDisplay(in:strip.bounds,to:rep)
        if let data=rep.representation(using:.png,properties:[:]){try? data.write(to:URL(fileURLWithPath:path));print("PNG \(rep.pixelsWide)x\(rep.pixelsHigh)")}
    }
}

let args=CommandLine.arguments
if args.contains("--self-test") { selfTest() }
else if args.contains("--asset-diagnose") {
    let ci=args.firstIndex(of:"--cache-dir"),si=args.firstIndex(of:"--snapshot")
    let dir=ci.flatMap{$0+1<args.count ? args[$0+1]:nil} ?? NSTemporaryDirectory()+"FloatMonitor-icon-test"
    diagnoseAssets(cache:URL(fileURLWithPath:dir),requireDisk:args.contains("--require-disk"),snapshot:si.flatMap{$0+1<args.count ? args[$0+1]:nil})
}
else if args.contains("--diagnose") { let i=args.firstIndex(of:"--snapshot");diagnose(snapshot:i.flatMap{$0+1<args.count ? args[$0+1] : nil}, verifyMenuBar:args.contains("--menu-bar")) }
else {
    let application=NSApplication.shared; let delegate=Controller()
    application.setActivationPolicy(.accessory);application.delegate=delegate;application.run()
}
