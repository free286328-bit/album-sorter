/// 영상에서 분석할 장면을 고른다. 영상 전체를 읽거나 보내지 않기 위한 단계다.
public enum FrameSampler {
    /// 훑어볼 시각(초). 길어도 24장을 넘지 않는다. 앞뒤의 암전과 로고를 피해 5% 안쪽만 쓴다.
    public static func scanTimes(duration: Double) -> [Double] {
        guard duration.isFinite, duration > 0 else { return [] }
        let count = min(24, max(3, Int(duration / 5) + 3))
        let start = duration * 0.05
        let step = duration * 0.9 / Double(count - 1)
        return (0..<count).map { start + step * Double($0) }
    }

    /// 중복 비교용 시각. 같은 영상이면 언제나 같은 자리를 비교하도록 길이에 비례해 고정한다.
    public static func fingerprintTimes(duration: Double) -> [Double] {
        guard duration.isFinite, duration > 0 else { return [] }
        return [0.2, 0.5, 0.8].map { $0 * duration }
    }

    /// 훑어본 장면 중 서로 가장 다른 것들을 골라 시간순으로 돌려준다. 단색 화면은 뺀다.
    public static func representatives(_ hashes: [ImageHash], limit: Int = 5, minimumDistance: Int = 10) -> [Int] {
        let usable = hashes.indices.filter { !hashes[$0].isFlat }
        guard limit > 0, let first = usable.isEmpty ? hashes.indices.first : usable[usable.count / 2] else { return [] }
        var chosen = [first]
        while chosen.count < limit {
            let next = usable
                .map { index in (index, chosen.map { hashes[index].distance(to: hashes[$0]) }.min()!) }
                .max { $0.1 < $1.1 }
            guard let next, next.1 >= minimumDistance else { break }
            chosen.append(next.0)
        }
        return chosen.sorted()
    }
}
