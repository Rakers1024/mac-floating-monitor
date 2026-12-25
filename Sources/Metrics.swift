import Foundation
import Darwin
import IOKit

enum Config {
    static let interval: TimeInterval = 5
    static let staleAfter: TimeInterval = 15
    static let ticker = URL(string: "https://fapi.binance.com/fapi/v2/ticker/price")!
}

struct Ticks {
    let user, system, idle, nice: UInt32
    static func read() -> Self? {
        var s = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let code = withUnsafeMutablePointer(to: &s) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard code == KERN_SUCCESS else { return nil }
        return Self(user: s.cpu_ticks.0, system: s.cpu_ticks.1, idle: s.cpu_ticks.2, nice: s.cpu_ticks.3)
    }
    func load(since p: Self) -> Double? {
        let busy = UInt64(user &- p.user) + UInt64(system &- p.system) + UInt64(nice &- p.nice)
        let sum = busy + UInt64(idle &- p.idle)
        return sum == 0 ? nil : 100 * Double(busy) / Double(sum)
    }
}

struct RAM {
    let used, total: Double
    var percent: Double { 100 * used / total }
    static func read() -> Self? {
        var s = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let code = withUnsafeMutablePointer(to: &s) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard code == KERN_SUCCESS else { return nil }
        let bytes = Double(ProcessInfo.processInfo.physicalMemory)
        let pages = max(0, Double(s.internal_page_count) - Double(s.purgeable_count)) + Double(s.wire_count) + Double(s.compressor_page_count)
        let used = min(bytes, pages * Double(vm_kernel_page_size))
        guard bytes > 0 else { return nil }
        return Self(used: used, total: bytes)
    }
}

// Read the hardware driver's own device utilization; never substitute renderer/CPU load.
func gpuLoad() -> Double? {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(iterator) }
    var readings: [Double] = []
    while true {
        let service = IOIteratorNext(iterator)
        guard service != 0 else { break }
        defer { IOObjectRelease(service) }
        guard let raw = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
              let number = raw["Device Utilization %"] as? NSNumber,
              (0.0...100.0).contains(number.doubleValue) else { continue }
        readings.append(number.doubleValue)
    }
    return readings.max()
}

struct Quote: Equatable {
    var values:[String:Double]
    init(btc:Double,eth:Double){values=["BTC":btc,"ETH":eth]}
    init(values:[String:Double]){self.values=values}
    var btc:Double?{values["BTC"]}
    var eth:Double?{values["ETH"]}
    static func parse(_ data: Data) throws -> Self {
        let values=try parseFutures(data,assets:AssetSpec.defaults)
        guard values.count==2 else{throw URLError(.cannotParseResponse)}
        return Self(values:values)
    }
    static func parseFutures(_ data:Data,assets:[AssetSpec])throws->[String:Double] {
        struct Row:Decodable{let symbol:String;let price:String}
        let rows=try JSONDecoder().decode([Row].self,from:data)
        let byPair=Dictionary(rows.map{($0.symbol,$0.price)},uniquingKeysWith:{a,_ in a})
        var out:[String:Double]=[:]
        for a in assets{if let p=a.futuresPair,let raw=byPair[p],let n=Double(raw),n.isFinite,n>0{out[a.symbol]=n}}
        return out
    }
}

struct PriceState {
    var quote:Quote?
    var previous:Quote?
    var lastSuccess:Date?
    var failed=false
    private var dates:[String:Date]=[:]
    private var missing=Set<String>()
    mutating func received(_ q:Quote,at t:Date,requested:Set<String>?=nil){
        previous=quote
        var all=quote?.values ?? [:]
        for (sym,n) in q.values{all[sym]=n;dates[sym]=t;missing.remove(sym)}
        quote=Quote(values:all);lastSuccess=t;failed=false
        if let requested=requested{missing.formUnion(requested.subtracting(q.values.keys))}
    }
    mutating func failure(_ symbols:Set<String>){missing.formUnion(symbols)}
    mutating func forget(_ symbols:Set<String>){
        for symbol in symbols{
            quote?.values.removeValue(forKey:symbol)
            previous?.values.removeValue(forKey:symbol)
            dates.removeValue(forKey:symbol)
            missing.remove(symbol)
        }
    }
    func stale(_ symbol:String,at t:Date)->Bool{
        failed || missing.contains(symbol) || (dates[symbol].map{t.timeIntervalSince($0)>Config.staleAfter} ?? false)
    }
    func stale(at t:Date)->Bool{failed || !missing.isEmpty || (lastSuccess.map{t.timeIntervalSince($0)>Config.staleAfter} ?? false)}
}

final class PublicFeed {
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil;c.httpCookieStorage = nil
        c.timeoutIntervalForRequest = 4.5;c.timeoutIntervalForResource = 4.8
        return URLSession(configuration:c)
    }()
    func fetch(assets:[AssetSpec]=AssetSpec.defaults,audit:((Data,Quote)->Void)?=nil,_ complete:@escaping(Result<Quote,Error>)->Void) {
        let supported=assets.filter{$0.futuresPair != nil}
        guard !supported.isEmpty else{complete(.success(Quote(values:[:])));return}
        var request=URLRequest(url:Config.ticker);request.setValue("application/json",forHTTPHeaderField:"Accept")
        // Public USDT-margined perpetual ticker, all contracts in a single call.
        // Filter by exact verified exchange symbol; no spot or USD fallback.
        session.dataTask(with:request){data,res,error in
            let result:Result<Quote,Error>=Result{
                if let error=error{throw error}
                guard let http=res as? HTTPURLResponse,(200...299).contains(http.statusCode),let data=data else{throw URLError(.badServerResponse)}
                let result=try Quote.parseFutures(data,assets:supported)
                guard !result.isEmpty else{throw URLError(.cannotParseResponse)}
                return Quote(values:result)
            }
            DispatchQueue.main.async{
                if let data=data,case .success(let quote)=result{audit?(data,quote)}
                complete(result)
            }
        }.resume()
    }
}
