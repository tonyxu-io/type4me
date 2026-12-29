import Foundation

/// What two initials mean most often when people write to each other. The
/// engine only knows how often a word is printed, which puts 环境 before 回家
/// for hj and 具体 before 今天 for jt. Full pinyin says enough by itself.
///
/// Only pairs where the engine's order is off are listed, likeliest first.
/// Words the engine doesn't offer for the letters are passed over.
enum EverydayInitials {
    private static let words: [String: [String]] = {
        var words: [String: [String]] = [:]
        for line in table.split(separator: "\n") {
            let parts = line.split(separator: " ").map(String.init)
            words[parts[0]] = Array(parts.dropFirst())
        }
        return words
    }()

    /// `syllables` as typed: h, j. zh, ch and sh count as z, c and s, whose
    /// words include theirs.
    static func words(for syllables: [String]) -> [String] {
        guard syllables.count == 2, areInitials(syllables) else { return [] }
        return words[syllables.map { String($0.prefix(1)) }.joined()] ?? []
    }

    static func areInitials(_ syllables: [String]) -> Bool {
        !syllables.isEmpty && syllables.allSatisfy { !$0.isEmpty && !$0.contains(where: "aeiouv".contains) }
    }

    static var pairs: [String] { words.keys.sorted() }

    private static let table = """
    bb 宝宝 爸爸
    bc 不错
    bp 不怕
    bw 帮我 把我
    cc 常常
    cd 吃的
    cg 成功 超过
    cj 参加 超级
    cm 出门
    cq 出去
    cs 超市 城市
    ct 餐厅 春天
    dc 到处 多次
    dd 等等 到底
    dh 电话 的话
    dn 电脑 当年
    dw 等我 对我
    dz 带着 地址
    fd 饭店
    fm 父母 方面
    fn 烦恼
    fq 放弃 父亲
    fz 反正 发展
    gc 刚才 过程
    gg 刚刚 哥哥
    gh 刚好 更好
    gj 感觉 国家
    gl 过来
    gm 干嘛
    gn 给你
    gw 给我
    gx 感谢 高兴
    hb 还不 好吧
    hc 好吃 火车
    hg 火锅
    hh 哈哈 还好
    hj 回家 好久 很久
    hk 好看 很快
    hl 好了 回来 后来
    hm 还没 好吗
    hq 回去 好奇
    hr 忽然
    ht 后天 回头
    jc 经常 坚持
    jh 计划 结婚
    jj 姐姐 解决
    jk 健康
    jl 家里
    jm 见面
    jn 今年
    jr 居然 竟然
    jt 今天 家庭
    jw 今晚
    jz 就在 简直
    kc 开车
    kf 咖啡
    kj 看见
    kp 可怕 靠谱
    kq 空气
    kt 空调
    kx 开心 可惜
    ld 来的
    lh 厉害
    lj 了解
    lk 离开
    ll 来了
    ls 老师
    mb 明白
    mh 美好
    mk 门口
    mn 明年
    ms 没事 马上
    mt 明天 每天
    nl 哪里 那里
    nm 你们 那么
    nn 那你
    nq 你去
    ns 你说 你是
    nz 你在 那种
    nb 那边
    pb 跑步 旁边
    pd 排队
    pl 漂亮
    pw 陪我
    pz 拍照
    qc 清楚
    qj 请假
    qw 请问 千万
    qx 取消
    rw 让我 认为
    rz 认真
    sc 上次
    sd 是的
    sj 时间 手机
    sk 上课
    sl 算了
    ss 试试 随时
    sw 上午
    tf 头发
    th 挺好
    tq 天气
    ty 同意
    tz 通知
    wb 我不
    wg 我刚
    wh 我还 我会
    wj 我就 忘记
    wk 我看
    wn 我能
    wq 我去 完全
    wz 我在
    xc 下次
    xd 想到
    xf 幸福 想法
    xg 习惯 效果
    xk 辛苦
    xn 想你
    xq 心情 需求
    xs 小时 学生
    xw 希望 下午
    xx 谢谢 学习 信息
    yc 一次
    yf 衣服
    yj 已经
    yl 原来
    ym 也没
    yn 一年
    yq 一起 以前
    yx 一下 一些
    yz 一直
    zc 这次 支持
    zf 早饭
    zj 自己 最近
    zp 照片
    zt 昨天
    zz 正在
    """
}
