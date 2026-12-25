import AppKit
import CryptoKit

struct AssetSpec: Codable, Equatable, Hashable {
    let symbol: String
    let name: String
    let logoURL: URL?
    // Optional for migrated, delisted or unsupported selections.
    let futuresPair: String?
    var priceDecimals: Int? = nil
    var currency: String { "USDT" }
    var provider: String { "Binance U 本位永续" }
    static let defaults: [AssetSpec] = [
        AssetSpec(symbol:"BTC",name:"Bitcoin",logoURL:nil,futuresPair:"BTCUSDT"),
        AssetSpec(symbol:"ETH",name:"Ethereum",logoURL:nil,futuresPair:"ETHUSDT")
    ]
    static func trustedLogo(_ raw:String?) -> URL? {
        guard let raw=raw, let url=URL(string:raw), url.scheme=="https",
              let host=url.host?.lowercased(),
              host=="bin.bnbstatic.com" || host=="www.binance.com" || host=="public.bnbstatic.com" else { return nil }
        return url
    }
    func with(pair:String?,logo:URL?=nil)->Self {
        Self(symbol:symbol,name:name,logoURL:logo ?? logoURL,futuresPair:pair,priceDecimals:priceDecimals)
    }
}

final class AssetSelection {
    static let key = "selectedAssets"
    static let limit = 8
    private let defaults: UserDefaults
    private(set) var assets: [AssetSpec]
    init(defaults:UserDefaults) {
        self.defaults=defaults
        let saved=defaults.data(forKey:Self.key).flatMap { try? JSONDecoder().decode([AssetSpec].self,from:$0) }
        var seen=Set<String>()
        let cleaned=(saved ?? AssetSpec.defaults).filter { !$0.symbol.isEmpty && seen.insert($0.symbol).inserted }
        // Previous version stored spot/USD descriptors; Codable ignores those
        // obsolete fields. Only the two known default contracts can be restored
        // before the authoritative USDT perpetual catalog is verified.
        let isLegacy=defaults.integer(forKey:Self.key+".schema")<2
        assets=Array(cleaned.prefix(Self.limit)).map{ a in
            if isLegacy,a.futuresPair==nil,let d=AssetSpec.defaults.first(where:{$0.symbol==a.symbol}){return a.with(pair:d.futuresPair)}
            return a
        }
        if isLegacy{save()}
    }
    func save() { if let encoded=try? JSONEncoder().encode(assets) { defaults.set(encoded,forKey:Self.key); defaults.set(2,forKey:Self.key+".schema") } }
    @discardableResult func add(_ asset:AssetSpec)->Bool {
        guard asset.futuresPair != nil, assets.count<Self.limit, !assets.contains(where:{$0.symbol==asset.symbol}) else{return false}
        assets.append(asset);save();return true
    }
    func remove(at i:Int) { guard assets.indices.contains(i) else{return};assets.remove(at:i);save() }
    @discardableResult func move(from i:Int, by delta:Int)->Bool {
        let dest=i+delta;guard assets.indices.contains(i),assets.indices.contains(dest) else{return false}
        assets.swapAt(i,dest);save();return true
    }
    @discardableResult func enrich(with catalog:[AssetSpec],marketVerified:Bool)->Bool {
        let map=Dictionary(catalog.map{($0.symbol,$0)},uniquingKeysWith:{a,_ in a})
        let prior=assets
        assets=assets.map{ old in
            if let spec=map[old.symbol]{return spec.with(pair:spec.futuresPair,logo:spec.logoURL ?? old.logoURL)}
            return marketVerified ? old.with(pair:nil) : old
        }
        if prior != assets {save();return true};return false
    }
}

/// Official public metadata endpoints. Fetch once per app session; a failure
/// leaves stored selections usable. No account information or credentials.
final class AssetCatalog {
    static let logosURL=URL(string:"https://www.binance.com/bapi/asset/v2/public/asset/asset/get-all-asset")!
    static let marketsURL=URL(string:"https://fapi.binance.com/fapi/v1/exchangeInfo")!
    private struct LogoEnvelope:Decodable { struct Entry:Decodable {let assetCode:String;let assetName:String?;let logoUrl:String?;let fullLogoUrl:String?};let data:[Entry]? }
    private struct MarketEnvelope:Decodable {
        struct Pair:Decodable {
            struct Filter:Decodable{let filterType:String;let tickSize:String?}
            let symbol:String;let status:String;let baseAsset:String;let quoteAsset:String;let marginAsset:String;let contractType:String;let filters:[Filter]?
            var decimals:Int? {
                guard let tick=filters?.first(where:{$0.filterType=="PRICE_FILTER"})?.tickSize else{return nil}
                guard let dot=tick.firstIndex(of:".") else{return 0}
                let fraction=tick[tick.index(after:dot)...]
                guard let last=fraction.lastIndex(where:{$0 != "0"}) else{return 0}
                return fraction.distance(from:fraction.startIndex,to:last)+1
            }
        }
        let symbols:[Pair]
    }
    static func merge(logos:Data?,markets:Data?)->[AssetSpec]? {
        let logoEntries=logos.flatMap{try? JSONDecoder().decode(LogoEnvelope.self,from:$0).data} ?? []
        let icons=Dictionary(logoEntries.map{($0.assetCode.uppercased(),$0)},uniquingKeysWith:{a,_ in a})
        guard let markets=markets,let decoded=try? JSONDecoder().decode(MarketEnvelope.self,from:markets) else{return nil}
        let pairs=decoded.symbols.filter{$0.status=="TRADING" && $0.quoteAsset=="USDT" && $0.marginAsset=="USDT" && $0.contractType=="PERPETUAL"}
        let active=Dictionary(pairs.map{($0.baseAsset.uppercased(),$0)},uniquingKeysWith:{a,_ in a})
        return active.keys.sorted().compactMap{ symbol in
            guard let pair=active[symbol] else{return nil}
            // A multiplier contract retains its exact base symbol and unscaled
            // contract price. Use underlying token artwork only if official.
            var logo=icons[symbol]
            if logo==nil{
                for prefix in ["1000000","100000","10000","1000"] where symbol.hasPrefix(prefix){
                    if let found=icons[String(symbol.dropFirst(prefix.count))]{logo=found;break}
                }
            }
            let url=AssetSpec.trustedLogo(logo?.logoUrl) ?? AssetSpec.trustedLogo(logo?.fullLogoUrl)
            return AssetSpec(symbol:symbol,name:logo?.assetName ?? symbol,logoURL:url,futuresPair:pair.symbol,priceDecimals:pair.decimals)
        }
    }

    private let session:URLSession = {
        let cfg=URLSessionConfiguration.ephemeral;cfg.timeoutIntervalForRequest=12;cfg.timeoutIntervalForResource=18
        return URLSession(configuration:cfg)
    }()
    private(set) var assets:[AssetSpec]=[]
    private(set) var loading=false
    private(set) var loaded=false
    private(set) var marketVerified=false
    private var callbacks:[([AssetSpec],Bool)->Void]=[]
    func load(_ done:@escaping ([AssetSpec],Bool)->Void) {
        if loaded {done(assets,true);return}
        callbacks.append(done);guard !loading else{return};loading=true
        let urls=[Self.logosURL,Self.marketsURL]
        var bodies=[Data?](repeating:nil,count:urls.count)
        let group=DispatchGroup()
        for (i,url) in urls.enumerated(){
            group.enter()
            session.dataTask(with:url){data,res,_ in
                DispatchQueue.main.async {
                    if let http=res as? HTTPURLResponse,(200...299).contains(http.statusCode){bodies[i]=data}
                    group.leave()
                }
            }.resume()
        }
        group.notify(queue:.main){[weak self] in
            guard let self=self else{return}
            let result=Self.merge(logos:bodies[0],markets:bodies[1])
            self.marketVerified=result != nil
            self.assets=result ?? self.assets
            self.loaded=self.marketVerified && bodies[0] != nil
            self.loading=false
            let cbs=self.callbacks;self.callbacks=[];cbs.forEach{$0(self.assets,self.loaded)}
        }
    }
}

final class IconStore {
    static let ttl: TimeInterval = 14 * 24 * 3600
    static let failureTTL: TimeInterval = 3600
    private let session:URLSession
    private let directory:URL
    private var images:[URL:NSImage]=[:], pending=Set<URL>(), failed:[URL:Date]=[:]
    private(set) var networkRequests=0
    init(session:URLSession=URLSession(configuration:.ephemeral),directory:URL?=nil) {
        self.session=session
        self.directory=directory ?? FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("local.floatmonitor.mac/icons",isDirectory:true)
    }
    private func file(_ url:URL,negative:Bool=false)->URL {
        let key=SHA256.hash(data:Data(url.absoluteString.utf8)).map{String(format:"%02x",$0)}.joined()
        return directory.appendingPathComponent(key+(negative ? ".failed":".image"))
    }
    private func fresh(_ url:URL,ttl:TimeInterval)->Bool {
        guard let date=(try? url.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate else{return false}
        return Date().timeIntervalSince(date)<ttl
    }
    private func saved(_ url:URL)->NSImage? {
        let path=file(url)
        guard fresh(path,ttl:Self.ttl),let bytes=try? Data(contentsOf:path),bytes.count<=1_000_000,
              let img=NSImage(data:bytes),img.isValid else{return nil}
        return img
    }
    private func store(_ data:Data,at path:URL) {
        try? FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        try? data.write(to:path,options:.atomic)
        // Bound the cache to 64 files, oldest modification date first.
        let entries=(try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.contentModificationDateKey],options:[.skipsHiddenFiles])) ?? []
        let known=entries.filter{$0.pathExtension=="image" || $0.pathExtension=="failed"}.sorted {
            let a=(try? $0.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let b=(try? $1.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return a>b
        }
        for old in known.dropFirst(64){try? FileManager.default.removeItem(at:old)}
    }
    func image(for asset:AssetSpec)->NSImage? {
        guard let url=asset.logoURL else{return nil};return images[url]
    }
    func load(_ assets:[AssetSpec],changed:@escaping ()->Void) {
        for asset in assets {
            guard let url=AssetSpec.trustedLogo(asset.logoURL?.absoluteString),images[url]==nil,
                  !pending.contains(url) else{continue}
            if let hit=saved(url){images[url]=hit;changed();continue}
            if let retry=failed[url],retry>Date(){continue}
            if fresh(file(url,negative:true),ttl:Self.failureTTL){continue}
            pending.insert(url);networkRequests += 1
            var req=URLRequest(url:url);req.timeoutInterval=8
            session.dataTask(with:req){[weak self] data,res,_ in
                DispatchQueue.main.async {
                    guard let self=self else{return}
                    self.pending.remove(url)
                    if let http=res as? HTTPURLResponse,(200...299).contains(http.statusCode),
                       let final=http.url,AssetSpec.trustedLogo(final.absoluteString) != nil,
                       let d=data,d.count<=1_000_000,let img=NSImage(data:d),img.isValid {
                        self.images[url]=img;self.store(d,at:self.file(url));changed()
                    } else {
                        self.failed[url]=Date().addingTimeInterval(Self.failureTTL)
                        self.store(Data(),at:self.file(url,negative:true))
                    }
                }
            }.resume()
        }
    }
}
