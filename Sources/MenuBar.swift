import AppKit

enum MenuMetric: Hashable {
    case coin(String),cpu,gpu,memory
    static var btc:Self{.coin("BTC")}
    static var eth:Self{.coin("ETH")}
    static var allCases:[Self]{available(AssetSpec.defaults)}
    static func available(_ assets:[AssetSpec])->[Self]{assets.map{.coin($0.symbol)}+[.cpu,.gpu,.memory]}
    var rawValue:String{
        switch self {case .coin(let s):return "coin:"+s;case .cpu:return "cpu";case .gpu:return "gpu";case .memory:return "memory"}
    }
    init?(rawValue:String){
        switch rawValue{
        case "btc":self = .btc
        case "eth":self = .eth
        case "cpu":self = .cpu
        case "gpu":self = .gpu
        case "memory":self = .memory
        default:
            guard rawValue.hasPrefix("coin:"),!rawValue.dropFirst(5).isEmpty else{return nil}
            self = .coin(String(rawValue.dropFirst(5)))
        }
    }
    var label:String{
        switch self{case .coin(let s):return s;case .cpu:return "CPU";case .gpu:return "GPU";case .memory:return "内存"}
    }
}

final class MenuBarDisplay {
    static let selectionKey="menuBarMetrics"
    private let defaults:UserDefaults
    private(set) var selected:Set<MenuMetric>
    private(set) var available:[MenuMetric]
    private(set) var status:NSStatusItem?
    init(defaults:UserDefaults,assets:[AssetSpec]=AssetSpec.defaults){
        self.defaults=defaults;available=MenuMetric.available(assets)
        selected=Set((defaults.stringArray(forKey:Self.selectionKey) ?? []).compactMap(MenuMetric.init(rawValue:))).intersection(available)
        // One-time migration from the former default (no menu-bar entry).
        // Once initialized, an intentional all-off selection stays all-off,
        // with the settings icon always available.
        if defaults.integer(forKey:Self.selectionKey+".schema")<2{
            if selected.isEmpty{
                let active=assets.filter{$0.futuresPair != nil}
                let first=active.first(where:{$0.symbol=="BTC"}) ?? active.first
                selected=[first.map{MenuMetric.coin($0.symbol)} ?? .cpu]
            }
            set(selected)
            defaults.set(2,forKey:Self.selectionKey+".schema")
        }
    }
    func updateAvailable(_ assets:[AssetSpec]){
        available=MenuMetric.available(assets);set(selected.intersection(available))
    }
    func set(_ choices:Set<MenuMetric>){
        selected=choices.intersection(available)
        defaults.set(available.filter{selected.contains($0)}.map(\.rawValue),forKey:Self.selectionKey)
    }
    func toggle(_ metric:MenuMetric){
        var choices=selected
        if choices.contains(metric){choices.remove(metric)}else{choices.insert(metric)}
        set(choices)
    }
    func text(from strip:Strip,at date:Date=Date())->String{
        return available.filter{selected.contains($0)}.map{m in
            let value:String
            switch m{
            case .coin(let symbol):
                let price=strip.assets.first(where:{$0.symbol==symbol})?.futuresPair == nil ? nil:strip.prices.quote?.values[symbol]
                let stale=strip.prices.stale(symbol,at:date)
                value=strip.fmt(price,decimals:strip.assets.first(where:{$0.symbol==symbol})?.priceDecimals)+(stale && price != nil ? "*":"")
            case .cpu:value=strip.pct(strip.cpu)
            case .gpu:value=strip.pct(strip.gpu)
            case .memory:value=strip.pct(strip.ram?.percent)
            }
            return "\(m.label) \(value)"
        }.joined(separator:"  ·  ")
    }
    func update(from strip:Strip,menu:NSMenu){
        if status==nil{
            let new=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
            new.menu=menu;new.isVisible=true;status=new
        }
        guard let item=status,let button=item.button else{return}
        let title=text(from:strip)
        if selected.isEmpty{
            if button.image==nil{
                let glyph=NSImage(systemSymbolName:"waveform.path.ecg",accessibilityDescription:"浮光监控")
                glyph?.isTemplate=true;button.image=glyph
            }
            if !button.title.isEmpty{button.title=""}
            button.imagePosition = .imageOnly
            item.length=NSStatusItem.squareLength
            button.setAccessibilityLabel("浮光监控")
        }else{
            if button.image != nil{button.image=nil}
            button.imagePosition = .noImage
            item.length=NSStatusItem.variableLength
            if button.title != title{button.title=title}
            button.setAccessibilityLabel("浮光监控 "+title)
        }
        button.toolTip=strip.toolTip
    }
    func remove(){guard let old=status else{return};old.menu=nil;NSStatusBar.system.removeStatusItem(old);status=nil}
    deinit{remove()}
}
