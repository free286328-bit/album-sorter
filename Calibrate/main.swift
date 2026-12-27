import AVFoundation
import Vision
import ImageIO
struct Item { let label: String; let shoot: String; let whole: [Float]; let person: [Float]? }
let useCPU = ProcessInfo.processInfo.environment["CPU"] != nil
func run(_ r: VNImageBasedRequest, _ i: CGImage) {
    if useCPU, let st = try? r.supportedComputeStageDevices { for (k,v) in st { if let c = v.first(where: { if case .cpu = $0 { return true } else { return false } }) { r.setComputeDevice(c, for: k) } } }
    do { try VNImageRequestHandler(cgImage: i).perform([r]) } catch { print("ERR", error) } }
func vec(_ i: CGImage, _ a: CGRect?) -> [Float]? {
    let r = VNGenerateImageFeaturePrintRequest(); r.imageCropAndScaleOption = .scaleFill
    if let a { r.regionOfInterest = a }
    run(r, i); guard let p = r.results?.first else { return nil }
    var v = p.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    let l = v.reduce(0) { $0 + $1*$1 }.squareRoot(); v = v.map { $0/l }; return v
}
func item(_ i: CGImage, _ label: String, _ shoot: String) -> Item? {
    let h = VNDetectHumanRectanglesRequest(); h.upperBodyOnly = false; run(h, i)
    let b = (h.results ?? []).map(\.boundingBox).max { $0.width*$0.height < $1.width*$1.height }
    let ok = b.flatMap { $0.width*$0.height >= 0.02 ? $0.intersection(CGRect(x:0,y:0,width:1,height:1)) : nil }
    guard let w = vec(i, nil) else { return nil }
    return Item(label: label, shoot: shoot, whole: w, person: ok.flatMap { vec(i, $0) })
}
func d(_ a: [Float], _ b: [Float]) -> Float { zip(a,b).reduce(0) { $0 + ($1.0-$1.1)*($1.0-$1.1) }.squareRoot() }
var items: [Item] = []
for path in CommandLine.arguments.dropFirst() {
    let u = URL(fileURLWithPath: path), n = u.deletingPathExtension().lastPathComponent
    if u.pathExtension == "mp4" {
        let a = AVURLAsset(url: u); let g = AVAssetImageGenerator(asset: a); g.maximumSize = CGSize(width:1600,height:1600)
        let s = try await a.load(.duration).seconds
        for k in 0..<8 { if let f = try? await g.image(at: CMTime(seconds: s*(Double(k)+0.5)/8, preferredTimescale: 600)), let x = item(f.image, "\(n)-\(k)", n) { items.append(x) } }
    } else if let s = CGImageSourceCreateWithURL(u as CFURL, nil), let c = CGImageSourceCreateImageAtIndex(s,0,nil), let x = item(c, n, n) { items.append(x) }
}
if let i = items.first { let m = i.whole.map(abs).sorted(by: >); print("RESULT vector top", m.prefix(5), "median", m[m.count/2], "first", i.whole.prefix(6)) }
print("RESULT items", items.count, "people", items.filter { $0.person != nil }.count, "dim", items.first?.whole.count ?? 0)
func q(_ n: String, _ v: [Float]) { let s = v.sorted(); guard !s.isEmpty else { return print("RESULT",n,"none") }
    print("RESULT", n, "n=\(s.count)", [0,0.01,0.05,0.1,0.25,0.5,0.75,0.9,1].map { String(format:"%.2f", s[min(s.count-1,Int(Double(s.count)*$0))]) }.joined(separator:" ")) }
var sw:[Float]=[],sp:[Float]=[],sm:[Float]=[],dw:[Float]=[],dp:[Float]=[],dm:[Float]=[]
var per:[String:[Float]]=[:]
for i in items.indices { for j in items.indices where j>i { let a=items[i],b=items[j]; let w=d(a.whole,b.whole); let same=a.shoot==b.shoot
    if same { sw.append(w); per[a.shoot,default:[]].append(w) } else { dw.append(w) }
    if let p=a.person, let r=b.person { let x=d(p,r); if same { sp.append(x); sm.append((x+w)/2) } else { dp.append(x); dm.append((x+w)/2) } } } }
q("same whole",sw); q("same person",sp); q("same mean",sm); q("diff whole",dw); q("diff person",dp); q("diff mean",dm)
for (k,v) in per.sorted(by:{$0.key<$1.key}) { q("video "+k, v) }
