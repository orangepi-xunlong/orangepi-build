#!/bin/bash
# hi3403: SPI 启动（rootfs 在 TF mmcblk1 / SSD nvme0n1）时在数据盘上补全 GPT 分区表。
#
# 镜像是纯 dd 布局（0-1M boot_image、1-2M env、2-100M kernel、100M-盘尾 rootfs），
# 刻意不带任何 GPT 结构：GPT 主表区（LBA0-33）与 boot_image 物理重叠，镜像里放了
# 主表，dd 到 eMMC 就会砸掉 boot_image 头部、无法直接启动。板上分区视图始终由
# 内核 blkdevparts 提供，GPT 只影响 fdisk/PC 端工具的视图。
#
# SPI 启动的数据盘上没有 boot_image，LBA0-33 可以安全写 GPT：本服务开机在数据盘
# 上构造完整 GPT——LBA0 protective MBR、LBA1 主 header、LBA2-33 主 entries、盘尾
# backup entries+header，分区布局与 blkdevparts 一一对应。eMMC 启动（mmcblk0）
# 绝不写：主表区住在 boot_image 的 1M 内。禁止用 sgdisk/parted/fdisk 在板上重写
# 分区表——它们会写主表区砸掉 boot_image。
# 幂等：盘上内容与构造结果一致时不写。CRC32 借助 gzip 尾部字段计算，无额外依赖。

rootpart=${HI3403_ROOTPART_OVERRIDE:-$(findmnt -n -o SOURCE /)}
[[ $rootpart == /dev/*p* ]] || exit 0
disk=$(lsblk -n -o PKNAME $rootpart | head -1)
[[ -z $disk ]] && disk=$(echo $rootpart | sed -e 's|^/dev/||' -e 's/p[0-9]*$//')
diskdev="/dev/$disk"
[[ -b $diskdev ]] || exit 0

# 只允许 SPI 启动的数据盘（TF mmcblk1 / SSD nvme0n1，uEnv 固定映射）
[[ $disk == nvme0n1 || $disk == mmcblk1 ]] || exit 0

disksize=$(cat /sys/class/block/$disk/size 2>/dev/null)
[[ $disksize =~ ^[0-9]+$ ]] || exit 0

WORK=$(mktemp -d) || exit 0
trap 'rm -rf "$WORK"' EXIT

# GPT/blkdevparts 对齐布局（512B 扇区）：env 2048-4095、kernel 4096-204799、
# rootfs 204800-LastUsable
new_pe_lba=$(( disksize - 33 ))        # backup entries 起始 = backup PartitionEntryLBA
new_last_usable=$(( disksize - 34 ))   # LastUsableLBA / rootfs EndingLBA
disk_end_lba=$(( disksize - 1 ))

TYPE_GUID='0FC63DAF-8483-4772-8E79-3D69D8477DE4'   # sfdisk "linux" 默认类型，与旧镜像一致
DISK_GUID='48693334-3033-3468-6933-343033474450'

# 写 4 字节小端整数
write_u32()
{
	local v=$1 f=$2 o=$3
	printf "$(printf '\\x%02x\\x%02x\\x%02x\\x%02x' \
		$(( v & 255 )) $(( v >> 8 & 255 )) $(( v >> 16 & 255 )) $(( v >> 24 & 255 )))" \
		| dd of=$f bs=1 seek=$o conv=notrunc 2>/dev/null
}

# 写 8 字节小端整数（LBA < 2^63，512B 扇区下 64 位算术足够）
write_u64()
{
	local v=$1 f=$2 o=$3
	[[ $v -ge 0 ]] || return 1
	write_u32 $(( v & 4294967295 )) $f $o && write_u32 $(( v >> 32 )) $f $(( o + 4 ))
}

# 写 16 字节 GUID（mixed-endian：前 3 组小端、后 2 组原序）
write_guid()
{
	local f=$1 o=$2 g=$3
	printf "\x${g:6:2}\x${g:4:2}\x${g:2:2}\x${g:0:2}\x${g:11:2}\x${g:9:2}\x${g:16:2}\x${g:14:2}\x${g:19:2}\x${g:21:2}\x${g:24:2}\x${g:26:2}\x${g:28:2}\x${g:30:2}\x${g:32:2}\x${g:34:2}" \
		| dd of=$f bs=1 seek=$o conv=notrunc 2>/dev/null
}

# stdin 的 CRC32（小端 4 字节）：gzip 流末尾 8 字节 = CRC32 + ISIZE
crc32_of()
{
	gzip -1 -n -c | tail -c 8 | head -c 4
}

# ---- 16KiB 分区条目区：3 个分区，其余清零 ----
dd if=/dev/zero of=$WORK/entries bs=1024 count=16 status=none
mk_entry()   # $1=序号 $2=名称 $3=起始LBA $4=结束LBA $5=唯一GUID
{
	local o=$(( $1 * 128 )) n=$2 i
	write_guid $WORK/entries $o $TYPE_GUID
	write_guid $WORK/entries $(( o + 16 )) $5
	write_u64 $3 $WORK/entries $(( o + 32 ))
	write_u64 $4 $WORK/entries $(( o + 40 ))
	for (( i = 0; i < ${#n}; i++ )); do   # 名称按 UTF-16LE 写到 offset 56
		printf "\x$(printf %02x "'${n:i:1}")\x00" \
			| dd of=$WORK/entries bs=1 seek=$(( o + 56 + i * 2 )) conv=notrunc 2>/dev/null
	done
}
mk_entry 0 env    2048   4095             3F0E4A01-9C7B-4E52-B8D1-02A4C6E80911
mk_entry 1 kernel 4096   204799           4A1F5B12-AD8C-5F63-C9E2-13B5D7F91A22
mk_entry 2 rootfs 204800 $new_last_usable 5B2A6C23-BE9D-4A74-DAF3-24C6E80A2B33

mk_header()   # $1=输出文件 $2=MyLBA $3=AlternateLBA $4=PartitionEntryLBA
{
	dd if=/dev/zero of=$1 bs=512 count=1 status=none
	printf 'EFI PART' | dd of=$1 bs=1 seek=0 conv=notrunc 2>/dev/null
	write_u32 65536 $1 8                   # 修订版 1.0
	write_u32 92 $1 12                     # header 大小
	write_u64 $2 $1 24
	write_u64 $3 $1 32
	write_u64 34 $1 40                     # FirstUsableLBA
	write_u64 $new_last_usable $1 48
	write_guid $1 56 $DISK_GUID
	write_u64 $4 $1 72
	write_u32 128 $1 80                    # 条目数
	write_u32 128 $1 84                    # 条目大小
	# PartitionEntryArrayCRC32(@88)：对整个 16KiB 条目区计算
	dd if=$WORK/entries bs=1 count=16384 status=none | crc32_of \
		| dd of=$1 bs=1 seek=88 conv=notrunc 2>/dev/null
	# HeaderCRC32(@16)：对前 92 字节计算，计算时本字段须为零
	dd if=/dev/zero of=$1 bs=1 seek=16 count=4 conv=notrunc 2>/dev/null
	head -c 92 $1 | crc32_of | dd of=$1 bs=1 seek=16 conv=notrunc 2>/dev/null
}

# protective MBR（LBA0）：type 0xEE 保护项 + 0x55AA 签名
dd if=/dev/zero of=$WORK/pmbr bs=512 count=1 status=none
printf '\x00\x00\x02\x00\xee\xff\xff\xff' | dd of=$WORK/pmbr bs=1 seek=446 conv=notrunc 2>/dev/null
write_u32 1 $WORK/pmbr 454
if [[ $disksize -gt 4294967296 ]]; then
	write_u32 4294967295 $WORK/pmbr 458   # >2TiB 时 protective 大小封顶
else
	write_u32 $(( disksize - 1 )) $WORK/pmbr 458
fi
printf '\x55\xaa' | dd of=$WORK/pmbr bs=1 seek=510 conv=notrunc 2>/dev/null

mk_header $WORK/prim_head 1 $disk_end_lba 2
mk_header $WORK/bak_head $disk_end_lba 1 $new_pe_lba

cat $WORK/pmbr $WORK/prim_head $WORK/entries > $WORK/prim.bin   # LBA0-33，34 扇区
cat $WORK/entries $WORK/bak_head > $WORK/bak.bin                # 盘尾 33 扇区
[[ $(stat -c %s $WORK/prim.bin) -eq 17408 && $(stat -c %s $WORK/bak.bin) -eq 16896 ]] || exit 0

# 先写盘尾 backup 再写主表：中途断电最多留下"无表"状态，不会留下坏主表
if ! dd if=$diskdev bs=512 skip=$new_pe_lba count=33 2>/dev/null | cmp -s - $WORK/bak.bin; then
	dd if=$WORK/bak.bin of=$diskdev bs=512 seek=$new_pe_lba count=33 conv=notrunc,fsync
fi
if ! dd if=$diskdev bs=512 skip=0 count=34 2>/dev/null | cmp -s - $WORK/prim.bin; then
	dd if=$WORK/prim.bin of=$diskdev bs=512 seek=0 count=34 conv=notrunc,fsync
fi
exit 0
