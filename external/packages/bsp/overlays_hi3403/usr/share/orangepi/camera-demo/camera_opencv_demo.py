#!/usr/bin/env python3
# 摄像头 OpenCV 读取示例（板端运行）—— 把 AI Fly 的 MIPI 摄像头当普通 V4L2
# 摄像头用 OpenCV 消费：抓帧 -> 自定义处理 -> 存快照 / 弹窗预览。
#
# 设备（双摄常开，sample_gfbg 内嵌桥接持续写入）:
#   /dev/video8  座0 NV12 1920x1080     /dev/video9  座1 NV12
#   /dev/video10 座0 BGRx 1920x1080     /dev/video11 座1 BGRx
# OpenCV 建议用 NV12 设备（video8/9，帧小 4 倍）；BGRx 设备同样能直接打开。
#
# 注意：每个设备同一时刻只允许一个读者。本示例运行期间，cheese /
# camera-preview / camera-test.sh 打不开同一设备（EBUSY），反之亦然。
#
# 用法:
#   camera_opencv_demo.py                            # /dev/video8，跑 10 秒，末尾存快照
#   camera_opencv_demo.py --device /dev/video9       # 换摄像头座
#   camera_opencv_demo.py --seconds 0                # 一直跑，Ctrl-C 停
#   camera_opencv_demo.py --window                   # 桌面弹窗实时预览（需图形会话）
#   camera_opencv_demo.py --raw                      # 教学：CONVERT_RGB=0 手动 NV12->BGR
#   camera_opencv_demo.py --save my.png              # 指定快照路径
#
# 依赖: python3-opencv（desktop 镜像已预装；server 上 apt install python3-opencv）
import argparse
import sys
import time

import cv2


def open_capture(dev, raw):
    cap = cv2.VideoCapture(dev, cv2.CAP_V4L2)
    if not cap.isOpened():
        return None
    if raw:
        # 拿原始 NV12（一个 (h*3/2, w) 平面），自己转 BGR —— 想完全掌控
        # 色彩路径时用；默认路径(库内转换)在本板上是标准 NV12，直接可用
        cap.set(cv2.CAP_PROP_CONVERT_RGB, 0)
    return cap


def fourcc_text(v):
    v = int(v)
    return "".join(chr((v >> (8 * i)) & 0xFF) for i in range(4))


def to_bgr(frame, width):
    """raw 模式下 VideoCapture 给的是 NV12 封装（8UC2 或 8UC1 都可能），统一转 BGR"""
    if frame.ndim == 3 and frame.shape[2] == 2:
        frame = frame.reshape(-1, width)
    return cv2.cvtColor(frame, cv2.COLOR_YUV2BGR_NV12)


def main():
    ap = argparse.ArgumentParser(description="AI Fly 摄像头 OpenCV 读取示例")
    ap.add_argument("--device", default="/dev/video8",
                    help="video8/9=NV12(推荐), video10/11=BGRx (默认 %(default)s)")
    ap.add_argument("--seconds", type=float, default=10.0,
                    help="运行秒数, 0=一直跑直到 Ctrl-C (默认 %(default)s)")
    ap.add_argument("--window", action="store_true", help="弹窗实时预览（桌面会话内）")
    ap.add_argument("--raw", action="store_true",
                    help="CONVERT_RGB=0 拿原始 NV12, 手动转 BGR（对照用）")
    ap.add_argument("--save", default="camera_snapshot.png", help="快照保存路径")
    args = ap.parse_args()

    cap = open_capture(args.device, args.raw)
    if cap is None:
        print("打不开 %s —— 常见原因: 被其他读者占用(cheese/camera-preview/"
              "camera-test.sh)、设备不存在(v4l2loopback 没加载)、桥接没在跑"
              "(pgrep sample_gfbg)" % args.device)
        print("自检: v4l2-ctl -d %s --stream-mmap --stream-count=3" % args.device)
        return 1

    w = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH))
    h = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
    print("设备 %s: %s %dx%d%s"
          % (args.device, fourcc_text(cap.get(cv2.CAP_PROP_FOURCC)), w, h,
             "（raw NV12）" if args.raw else ""))

    n, shown = 0, 0
    t0 = time.monotonic()
    t_last = t0
    fps = 0.0
    last_disp = None
    try:
        while True:
            ok, frame = cap.read()
            if not ok:
                print("read() 失败 —— 桥接无帧(传感器没插/桥接退出)或设备被抢")
                return 1
            n += 1

            # ---- 你的处理写这里。示例: 中心 1/4 区域亮度 + 叠加状态文字 ----
            disp = to_bgr(frame, w) if args.raw else frame
            cy, cx = h // 2, w // 2
            roi = disp[cy - h // 8:cy + h // 8, cx - w // 8:cx + w // 8]
            bright = float(roi.mean())
            now = time.monotonic()
            if now - t_last >= 1.0:
                fps = (n - shown) / (now - t_last)
                shown, t_last = n, now
            cv2.putText(disp, "%s  %.1f fps  center=%d" % (args.device, fps, bright),
                        (16, 40), cv2.FONT_HERSHEY_SIMPLEX, 1.0, (0, 255, 0), 2)
            last_disp = disp

            if args.window:
                cv2.imshow("camera", disp)
                if cv2.waitKey(1) & 0xFF == 27:      # ESC 退出
                    break
            if 0 < args.seconds <= now - t0:
                break
    except KeyboardInterrupt:
        pass

    total = time.monotonic() - t0
    print("共 %d 帧 / %.1fs = %.1f fps" % (n, total, n / total if total else 0))
    if last_disp is not None and cv2.imwrite(args.save, last_disp):
        print("快照: %s" % args.save)
    cap.release()
    if args.window:
        cv2.destroyAllWindows()
    return 0


if __name__ == "__main__":
    sys.exit(main())
