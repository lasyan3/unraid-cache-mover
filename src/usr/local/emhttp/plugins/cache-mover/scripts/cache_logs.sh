#!/bin/bash
#
# rebuild the plugin log views from syslog
# usage: cache_logs.sh [clear]
#   clear: write a marker in syslog, only lines after the last marker are shown
#

################################
cache_cleaner_log="/usr/local/emhttp/plugins/cache-mover/cache_cleaner_log.txt"
cache_mover_log="/usr/local/emhttp/plugins/cache-mover/cache_mover_log.txt"
marker="--- logs cleared ---"

if [ "$1" = "clear" ]; then
	logger "cache-mover: $marker"
	logger "cache-cleaner: $marker"
	sleep 1
fi

### lines of one tag after the last marker, at most 999
show_log() {
	grep -i "$1" /var/log/syslog 2>/dev/null |
		awk -v m="$marker" 'index($0, m) { n = 0; next } { l[n++] = $0 } END { for (i = 0; i < n; i++) print l[i] }' |
		tail -n 999
}

##########################
show_log "cache-cleaner:" > "$cache_cleaner_log"
show_log "cache-mover:" > "$cache_mover_log"

exit;
