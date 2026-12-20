#!/bin/bash
#
# cache-mover shared helpers
# sourced by cache_mover1, cache_mover2 and cache_mover3 after the settings file
#

: "${rsync_copy:=rsync --stats -aht --mkpath}"

### folders waiting for cm_copy_folders: src_dir<TAB>dst_dir
cm_folder_queue=()

### pool path without leading / trailing slashes
pool="${pool#/}"
pool="${pool%/}"

### send an Unraid notification if enabled
# usage: cm_notify subject description
cm_notify() {
	if [ "$unraid_note" = "yes" ]; then
		/usr/local/emhttp/webGui/scripts/notify -e "Cache Mover Info" -s "$1" -d "$2" -i "normal" &
	fi
}

### open file descriptors pointing to /mnt, one per line: pid<TAB>fd<TAB>path
cm_open_fds() {
	find /proc/[0-9]*/fd -maxdepth 1 -type l -lname '/mnt/*' -printf '%h\t%f\t%l\n' 2>/dev/null |
		sed 's|^/proc/\([0-9]*\)/fd\t|\1\t|'
}

### true if the file descriptor is opened read only (skip files being written)
# usage: cm_fd_readonly pid fd
cm_fd_readonly() {
	local flags
	flags=$(awk '/^flags:/ {print $2}' "/proc/$1/fdinfo/$2" 2>/dev/null)
	[ -n "$flags" ] && [ $(( 8#$flags & 3 )) -eq 0 ]
}

### true if the path matches subfolders / filetypes and no exclusion
# subfolders, filetypes and exclusions are | separated regex
cm_media_match() {
	[ -n "$subfolders" ] && ! grep -qE -- "$subfolders" <<<"$1" && return 1
	[ -n "$filetypes" ] && ! grep -qE -- "$filetypes" <<<"$1" && return 1
	[ -n "$exclusions" ] && grep -qE -- "$exclusions" <<<"$1" && return 1
	return 0
}

### pool path of a disk path
# /mnt/disk3/Media/a.mkv -> /mnt/<pool>/Media/a.mkv
# /mnt/disks/ud1/Media/a.mkv -> /mnt/<pool>/Media/a.mkv
cm_pool_path() {
	local rest=${1#/mnt/}
	case $rest in
		disks/*) rest=${rest#disks/}; rest=${rest#*/} ;;
		*) rest=${rest#*/} ;;
	esac
	printf '/mnt/%s/%s\n' "$pool" "$rest"
}

### true if the pool has enough free space to receive source (file or dir)
# usage: cm_has_space source [existing_target]
cm_has_space() {
	local need have=0 avail
	need=$(du -sb -- "$1" 2>/dev/null | cut -f1)
	if [ -n "$2" ] && [ -e "$2" ]; then
		have=$(du -sb -- "$2" 2>/dev/null | cut -f1)
	fi
	avail=$(df -B1 --output=avail -- "/mnt/$pool" 2>/dev/null | tail -n 1 | tr -d ' ')
	[ -n "$need" ] && [ -n "$avail" ] || return 1
	need=$(( need - ${have:-0} ))
	[ "$need" -lt 0 ] && need=0
	### keep a 10% margin
	[ "$avail" -gt $(( need + need / 10 )) ]
}

### create the missing directories of dst_dir, copying owner and mode from src_dir
# avoids root owned 755 directories on the pool (Unraid shares are nobody:users)
# usage: cm_mkdirs_like src_dir dst_dir
cm_mkdirs_like() {
	local s=$1 d=$2 i
	local srcs=() dsts=()
	while [ ! -d "$d" ] && [ "$d" != "/" ]; do
		srcs=("$s" "${srcs[@]}")
		dsts=("$d" "${dsts[@]}")
		s=$(dirname -- "$s")
		d=$(dirname -- "$d")
	done
	for i in "${!dsts[@]}"; do
		mkdir -- "${dsts[$i]}" || return 1
		if [ -d "${srcs[$i]}" ]; then
			chown --reference="${srcs[$i]}" -- "${dsts[$i]}"
			chmod --reference="${srcs[$i]}" -- "${dsts[$i]}"
		fi
	done
}

### rsync with low io / cpu priority, returns the rsync exit code
# usage: cm_rsync source target
cm_rsync() {
	local rc
	# rsync_copy is a command line from the settings, split on purpose
	ionice -c2 -n7 nice -n 10 $rsync_copy "$1" "$2"
	rc=$?
	[ $rc -ne 0 ] && echo "rsync error $rc: $1 -> $2"
	return $rc
}

### add a directory to the postprocessing list (mover tuning exclusion)
cm_add_excl() {
	[ "$move_excl" = "yes" ] && [ -n "$move_excl_list" ] || return 0
	grep -qxF -- "$1" "$move_excl_list" 2>/dev/null || echo "$1" >> "$move_excl_list"
}

### remove an exact line from a list file
# usage: cm_list_remove line file
cm_list_remove() {
	local tmp
	[ -f "$2" ] || return 0
	tmp=$(mktemp) || return 1
	grep -vxF -- "$1" "$2" > "$tmp"
	cat "$tmp" > "$2"
	rm -f "$tmp"
}

### switch (or close) an open file descriptor from src to dst
# checks right before acting that the fd still points to src and that dst is complete
# usage: cm_switch pid fd src dst
cm_switch() {
	local pid=$1 fd=$2 src=$3 dst=$4 pos esc cmd
	[ "$switch_mode" = "switch" ] || [ "$switch_mode" = "close" ] || return 0
	if [ "$(readlink "/proc/$pid/fd/$fd" 2>/dev/null)" != "$src" ]; then
		echo "skip switch: fd $fd of pid $pid no longer points to $src"
		return 1
	fi
	if [ ! -f "$dst" ] || [ "$(stat -c %s -- "$src")" != "$(stat -c %s -- "$dst")" ]; then
		echo "skip switch: $dst missing or incomplete"
		return 1
	fi
	if [ "$switch_mode" = "close" ]; then
		echo "closing $src (pid $pid fd $fd)"
		fdclose "$pid" "$fd"
		return
	fi
	if ! command -v gdb >/dev/null 2>&1; then
		echo "Unable to find gdb, check readme"
		return 1
	fi
	### keep the read position, the new fd would start at offset 0 otherwise
	pos=$(awk '/^pos:/ {print $2}' "/proc/$pid/fdinfo/$fd" 2>/dev/null)
	pos=${pos:-0}
	### escape for a gdb string
	esc=${dst//\\/\\\\}
	esc=${esc//\"/\\\"}
	cmd=$(mktemp) || return 1
	cat > "$cmd" <<EOF
set \$cm_fd = (int)open("$esc", 0)
if \$cm_fd >= 0
  call (long)lseek(\$cm_fd, $pos, 0)
  call (int)dup2(\$cm_fd, $fd)
  call (int)close(\$cm_fd)
end
detach
quit
EOF
	gdb -q -batch -nx -p "$pid" -x "$cmd" >/dev/null 2>&1
	rm -f "$cmd"
	if [ "$(readlink "/proc/$pid/fd/$fd" 2>/dev/null)" = "$dst" ]; then
		echo "switched pid $pid fd $fd to $dst"
	else
		echo "switch failed for pid $pid fd $fd, playback continues from $src"
		return 1
	fi
}

### cache a media file from an array disk to the pool
# copies the played file, switches the given fds and queues the folder for cm_copy_folders
# usage: cm_cache_file disk_path [pid fd]...
cm_cache_file() {
	local src=$1 dst src_dir dst_dir copied="" has_fds=""
	shift
	[ $# -ge 2 ] && has_fds=1
	src_dir=$(dirname -- "$src")
	### already played from the pool, only update access time
	if [[ $src == /mnt/"$pool"/* ]]; then
		echo "update access time: $src_dir"
		touch -a -- "$src_dir" "$(dirname -- "$src_dir")"
		return 0
	fi
	dst=$(cm_pool_path "$src")
	dst_dir=$(dirname -- "$dst")
	if [ ! -f "$dst" ]; then
		if ! cm_has_space "$src"; then
			echo "not enough free space on $pool for $src, skipping"
			cm_notify "Space Note" "$src"
			return 1
		fi
		cm_mkdirs_like "$src_dir" "$dst_dir" || { echo "unable to create $dst_dir"; return 1; }
		echo "copy file: $src"
		cm_rsync "$src" "$dst" || return 1
		cm_notify "Copy File" "$dst"
		copied=1
	else
		echo "update access time: $dst_dir"
	fi
	cm_add_excl "$dst_dir"
	touch -a -- "$dst_dir" "$(dirname -- "$dst_dir")"
	while [ $# -ge 2 ]; do
		cm_switch "$1" "$2" "$src" "$dst"
		shift 2
	done
	### folder mode, the rest (subs, next episodes ...) is copied later by cm_copy_folders
	### so every played file is cached and switched first
	if [ "$rsync_mode" != "file" ] && { [ -n "$copied" ] || [ -n "$has_fds" ]; }; then
		cm_folder_queue+=("$src_dir"$'\t'"$dst_dir")
	fi
	return 0
}

### copy the folders queued by cm_cache_file, once each
cm_copy_folders() {
	local entry src_dir dst_dir
	local entries=()
	[ ${#cm_folder_queue[@]} -gt 0 ] || return 0
	mapfile -t entries < <(printf '%s\n' "${cm_folder_queue[@]}" | awk '!seen[$0]++')
	cm_folder_queue=()
	for entry in "${entries[@]}"; do
		src_dir=${entry%%$'\t'*}
		dst_dir=${entry#*$'\t'}
		if cm_has_space "$src_dir" "$dst_dir"; then
			echo "copy folder: $src_dir/"
			cm_rsync "$src_dir/" "$dst_dir/" < /dev/null && cm_notify "Copy Folder" "$dst_dir/"
		else
			echo "not enough free space on $pool for $src_dir, only the played file is cached"
		fi
	done
}
