#!/bin/bash
# camera-test.sh —— 摄像头 V4L2 链路回归测试（板端运行）
#
# 被测链路:
#   sensor -> VI -> VPSS -> sample_gfbg 内嵌桥接(GFBG_CAMERA=1, 双摄常开)
#     -> /dev/video8(座0 NV12)  /dev/video9(座1 NV12)    cheese 等通用应用
#     -> /dev/video10(座0 BGRx) /dev/video11(座1 BGRx)   camera-preview 直显
#
# 检查项（逐设备）:
#   1. 节点存在 + card label(cam0-NV12/cam1-NV12/cam0-BGRx/cam1-BGRx)
#   2. 独占模式: Device Caps 只含 Video Capture（exclusive_caps 必须写满
#      1,1,1,1, 否则 gst/cheese 枚举不到设备 —— 历史踩坑）
#   3. 帧格式: NV12/BGR4 1920x1080（由桥接 S_FMT 决定; 桥接没跑起来格式就不是它）
#   4. 出帧: 连续取 N 帧, sequence 持续推进
#   5. 帧率: 按帧实际到达时刻统计
#   6. 节点排队延迟: 读侧 DQBUF 时刻 - 帧内核时间戳（loopback 在桥接 write()
#      完成时打点）= 帧在节点里的排队时长(write->读出)。sensor->VI->VPSS->
#      桥接 write 之前的一段不在此数字内。
#   7. 内容抽查(NV12): 抽一帧 Y 平面做均匀性检查（全 0/全同值 => 黑屏或冻结）
#
# 用法:
#   camera-test.sh                    # 全部 4 个设备（约 30~60 秒）
#   camera-test.sh --device video10   # 只测一个
#   camera-test.sh --frames 30        # 每设备测量帧数（默认 90）
#   camera-test.sh --save-dir /tmp    # NV12 抽查 raw/PNG 的存放目录（默认 /tmp）
#
# 退出码: 0 = 无 FAIL（WARN 不影响）; 1 = 有 FAIL
#
# 注意:
#   * 本脚本不需要停桌面 —— 桥接与桌面共存是常态, 它只做读者, 不动 sample_gfbg。
#   * 同一设备同时只能有一个读者: cheese/camera-preview 正占用会被跳过(WARN)。
set -u

FRAMES=90
ONLY=""
SAVE_DIR=/tmp

usage() { awk 'NR>1{if ($0 !~ /^#/) exit; sub(/^# ?/, ""); print}' "$0"; exit 0; }
while [ $# -gt 0 ]; do
    case "$1" in
        --frames) shift; FRAMES="${1:-90}" ;;
        --device) shift; ONLY="${1:-}" ;;
        --save-dir) shift; SAVE_DIR="${1:-/tmp}" ;;
        -h|--help) usage ;;
        *) echo "未知参数: $1（-h 看用法）"; exit 2 ;;
    esac
    shift
done
[ "$FRAMES" -ge 10 ] 2>/dev/null || FRAMES=90

DEVBASE=${DEVBASE:-/dev}
V4L2CTL=${V4L2CTL:-v4l2-ctl}
FAIL=0
WARN=0
# 座无帧计数: cam0=video8+video10, cam1=video9+video11
CAM_DEAD=(0 0)
CAM_NV12_DISABLED=(0 0)

say_fail() { FAIL=1; echo "  [FAIL] $*"; }
say_warn() { WARN=1; echo "  [WARN] $*"; }
say_ok()   { echo "  [ok]   $*"; }

step() { echo; echo "=== $* ==="; }

if ! command -v "$V4L2CTL" >/dev/null 2>&1; then
    echo "!! 找不到 v4l2-ctl（v4l-utils 未安装）"; exit 1
fi

# ---------------------------------------------------------------------------
# python 辅助: 出帧/帧率/排队延迟测量 + NV12 内容抽查
# 出帧测量包一层 v4l2-ctl --verbose 拉流, 解析它打印的内核时间戳
# (ts-monotonic) 算排队延迟 —— 不自己拼 v4l2_buffer 结构体, 避开板上内核
# 的 UAPI 方言差异(64 位布局的 QBUF 会被运行内核当未知 ioctl 拒掉, 已实证)。
# ---------------------------------------------------------------------------
measure_dev() { # $1=/dev/videoN  输出: CAMTEST key=value 行; 退出码 0/3(无帧)/4(占用)/5(错误)
    python3 - "$1" "$FRAMES" << 'PYEOF'
import re, select, subprocess, sys, time

dev, want = sys.argv[1], int(sys.argv[2])
SKIP = 3                       # 丢掉刚 STREAMON 的头几帧(启动瞬态)
MON = time.CLOCK_MONOTONIC     # 与内核 ts-monotonic 同源
now = lambda: time.clock_gettime(MON)

try:
    p = subprocess.Popen(
        ["v4l2-ctl", "-d", dev, "--stream-mmap", "--stream-count", str(want + SKIP),
         "--stream-skip", str(SKIP), "--verbose"],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
except FileNotFoundError:
    print("CAMERR v4l2-ctl-missing"); sys.exit(5)

samples = []                   # (seq, ts, line_time)
deadline = now() + want / 5 + 10
err = ""
buf = ""
while now() < deadline:
    r, _, _ = select.select([p.stdout], [], [], 0.2)
    if not r:
        if p.poll() is not None:
            break
        if not samples and now() > deadline - (want / 5 + 10) + 5:
            break              # 一帧都没出过且已等 5 秒 => 链路无帧
        continue
    chunk = p.stdout.read(4096)
    if not chunk:
        break
    buf += chunk
    while "\n" in buf:
        line, buf = buf.split("\n", 1)
        if "dqbuf" not in line:
            err += line + "\n"
            continue
        m = re.search(r"seq:\s*(\d+).*?ts:\s*([\d.]+)", line)
        if m:
            samples.append((int(m.group(1)), float(m.group(2)), now()))
p.kill()
p.wait()

if "busy" in err.lower() or "resource busy" in err.lower():
    print("CAMERR busy"); sys.exit(4)
if "not found" in err.lower() or "No such file" in err.lower():
    print("CAMERR " + err.strip().splitlines()[-1]); sys.exit(5)
if len(samples) < 2:
    print("CAMERR no-frames"); sys.exit(3)

# fps 用内核时间戳差算(免疫输出批缓冲); 延迟只取最后一条输出行——它是
# 进程退出前最后一次 flush, 行到达时刻精确, 稳态读者下它就是真实排队时长
seqs = [s[0] for s in samples]
tss = [s[1] for s in samples]
fps = (len(samples) - 1) / (tss[-1] - tss[0])
lat_ms = (samples[-1][2] - tss[-1]) * 1000.0
seq_ok = all(b > a for a, b in zip(seqs, seqs[1:]))
print("CAMTEST dev=%s frames=%d fps=%.2f lat_ms=%.1f seq_ok=%d"
      % (dev, len(samples), fps, lat_ms, seq_ok))
PYEOF
}

content_check() { # $1=/dev/videoN $2=tag(NV12 设备)
    local dev="$1" tag="$2" out
    local raw="$SAVE_DIR/camera_test_$tag.raw"
    if ! timeout 8 "$V4L2CTL" -d "$dev" --stream-mmap --stream-count=1 \
            --stream-to="$raw" >/dev/null 2>&1; then
        say_warn "内容抽查: 抓帧失败（跳过）"
        return 0
    fi
    out=$(python3 - "$raw" << 'PYEOF'
import sys
d = open(sys.argv[1], 'rb').read()
y = d[: len(d) * 2 // 3]                     # NV12: 前 2/3 是 Y 平面(stride=width)
s = y[::997]                                 # 抽样 ~2100 点
mean = sum(s) / len(s)
var = sum((v - mean) ** 2 for v in s) / len(s)
print("ymin=%d ymax=%d ymean=%.1f ystd=%.1f" % (min(s), max(s), mean, var ** 0.5))
PYEOF
    ) || { say_warn "内容抽查: 分析失败（跳过）"; return 0; }
    echo "  内容抽查: $out"
    local ystd span
    ystd=$(echo "$out" | awk '{print $4}' | cut -d= -f2)
    span=$(echo "$out" | awk '{print $2}' | cut -d= -f2)
    if awk -v s="$ystd" -v sp="$span" 'BEGIN{exit !(s<2 && sp<16)}'; then
        say_warn "Y 平面近似均匀（黑屏/镜头遮挡/冻结?）"
    fi
}

png_convert() { # $1=raw 文件; desktop 镜像有 python3-opencv 则顺手转 PNG
    local raw="$1"
    [ -s "$raw" ] || return 0
    python3 - "$raw" << 'PYEOF' 2>/dev/null || return 0
import sys
import numpy as np, cv2
p = sys.argv[1]
d = np.fromfile(p, np.uint8)
rows = d.size // 1920                        # NV12 stride=width, 3110400 -> (1620, 1920)
d = d[: rows * 1920].reshape(rows, 1920)
cv2.imwrite(p.rsplit('.', 1)[0] + '.png', cv2.cvtColor(d, cv2.COLOR_YUV2BGR_NV12))
print("PNG: " + p.rsplit('.', 1)[0] + ".png")
PYEOF
}

# ---------------------------------------------------------------------------
# 设备表: 节点 标签 fourcc 座
# ---------------------------------------------------------------------------
test_dev() { # $1=videoN $2=期望标签 $3=期望fourcc $4=座(0/1)
    local d="$1" label="$2" fmt="$3" cam="$4"
    local dev="$DEVBASE/$d" rc out fps l50 l95 lmax seqok frames

    step "$d (期望: $label, $fmt 1920x1080)"

    if [ ! -e "$dev" ]; then
        say_fail "节点不存在 —— v4l2loopback 没加载? 查 /etc/modules 与
          systemctl is-active systemd-modules-load"
        CAM_DEAD[$cam]=$(( ${CAM_DEAD[$cam]} + 1 ))
        return
    fi

    local name
    name=$(cat "/sys/class/video4linux/$d/name" 2>/dev/null)
    if [ "$name" = "$label" ]; then
        say_ok "card label: $name"
    else
        say_fail "card label '$name' != '$label'（modprobe.d 参数被改?）"
    fi

    local caps
    caps=$("$V4L2CTL" -d "$dev" -D 2>/dev/null | sed -n '/Device Caps/,$p')
    if echo "$caps" | grep -q "Video Capture" && ! echo "$caps" | grep -q "Video Output"; then
        say_ok "Device Caps: 独占 capture（gst 枚举可见）"
    else
        say_fail "Device Caps 异常（exclusive_caps 未写满 1,1,1,1?）:
$caps"
    fi

    local gfmt fourcc wh
    gfmt=$("$V4L2CTL" -d "$dev" --get-fmt-video 2>/dev/null)
    fourcc=$(echo "$gfmt" | awk -F"'" '/Pixel Format/{print $2}')
    wh=$(echo "$gfmt" | awk '/Width\/Height/{gsub(/.*: */,""); print}')
    if [ "$fourcc" = "$fmt" ] && [ "$wh" = "1920/1080" ]; then
        say_ok "格式: $fourcc $wh（桥接已配置）"
    else
        say_fail "格式 '$fourcc' $wh != '$fmt' 1920/1080 —— 桥接没在写此设备?"
    fi

    out=$(measure_dev "$dev"); rc=$?
    frames=$(echo "$out" | grep -o 'frames=[0-9]*' | cut -d= -f2)
    fps=$(echo "$out" | grep -o 'fps=[0-9.]*' | cut -d= -f2)
    lat=$(echo "$out" | grep -o 'lat_ms=[0-9.]*' | cut -d= -f2)
    seqok=$(echo "$out" | grep -o 'seq_ok=[01]' | cut -d= -f2)

    case $rc in
        4) say_warn "设备被占用（cheese/camera-preview 在用?）—— 跳过出帧测量"
           return ;;
        5) say_fail "V4L2 错误: $(echo "$out" | grep CAMERR)"
           CAM_DEAD[$cam]=$(( ${CAM_DEAD[$cam]} + 1 ))
           return ;;
        3) say_fail "测量窗口内无帧"
           CAM_DEAD[$cam]=$(( ${CAM_DEAD[$cam]} + 1 ))
           [ "$fmt" = "NV12" ] && CAM_NV12_DISABLED[$cam]=1
           return ;;
    esac

    say_ok "出帧 $frames 帧, sequence 推进正常"
    if awk -v f="$fps" 'BEGIN{exit !(f<2)}'; then
        say_fail "帧率 $fps fps —— 桥接/传感器基本没跑"
        CAM_DEAD[$cam]=$(( ${CAM_DEAD[$cam]} + 1 ))
    elif awk -v f="$fps" 'BEGIN{exit !(f<10)}'; then
        say_warn "帧率 $fps fps 偏低（传感器满帧因型号而异, 一般 21~30）"
    else
        say_ok "帧率: $fps fps"
    fi
    [ "$seqok" = "1" ] || say_warn "sequence 有回退/重复（环形缓冲被追尾?）"

    echo "  节点排队延迟(write->读出): ${lat}ms"
    if awk -v v="$lat" 'BEGIN{exit !(v>250)}'; then
        say_warn "排队延迟过大 —— 节点队列行为异常（历史正常值 ~20~50ms）"
    fi

    [ "$fmt" = "NV12" ] && content_check "$dev" "$d"
    [ "$rc" = "0" ] || return 0
}

if [ -n "$ONLY" ]; then
    case "$ONLY" in
        video8)  test_dev video8  cam0-NV12  NV12  0 ;;
        video9)  test_dev video9  cam1-NV12  NV12  1 ;;
        video10) test_dev video10 cam0-BGRx BGR4  0 ;;
        video11) test_dev video11 cam1-BGRx BGR4  1 ;;
        *) echo "--device 取值: video8|video9|video10|video11"; exit 2 ;;
    esac
else
    test_dev video8  cam0-NV12  NV12  0
    test_dev video9  cam1-NV12  NV12  1
    test_dev video10 cam0-BGRx  BGR4  0
    test_dev video11 cam1-BGRx  BGR4  1
fi

step "汇总"
echo "  座0( MIPI_RX0)无帧设备数: ${CAM_DEAD[0]}/2   座1(MIPI_RX1)无帧设备数: ${CAM_DEAD[1]}/2"
for c in 0 1; do
    if [ "${CAM_DEAD[$c]}" -ge 2 ]; then
        say_fail "摄像头座$c 整座无帧 —— 传感器模块没插 / 桥接没起(pgrep sample_gfbg; \
需要 GFBG_CAMERA=1, 开机由 orangepi-hardware-optimization 注入)"
    elif [ "${CAM_DEAD[$c]}" -eq 1 ] && [ "${CAM_NV12_DISABLED[$c]}" = "1" ]; then
        say_warn "座$c 的 NV12 设备无帧而 BGRx 正常 —— 桥接可能已禁用 NV12 旁路
  (历史触发: stride!=width 或 raw write 失败, 看桥接 stdout)"
    fi
done
[ "${CAM_DEAD[0]}" -lt 2 ] && [ "${CAM_DEAD[1]}" -lt 2 ] && \
    say_ok "两个座都有帧" || true

for d in video8 video9; do
    png_convert "$SAVE_DIR/camera_test_$d.raw" 2>/dev/null
done

echo
if [ "$FAIL" = "1" ]; then
    echo "结果: FAIL（见上方 [FAIL] 项）"
    exit 1
fi
echo "结果: PASS$([ "$WARN" = "1" ] && echo "（含 [WARN] 项, 见上）")"
exit 0
