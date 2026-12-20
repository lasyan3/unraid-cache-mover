#!/bin/bash

################################
cache_cleaner_log="/usr/local/emhttp/plugins/cache-mover/cache_cleaner_log.txt"
cache_mover_log="/usr/local/emhttp/plugins/cache-mover/cache_mover_log.txt"

##########################
grep -i "cache-cleaner:" /var/log/syslog 2>/dev/null | tail -n 999 > "$cache_cleaner_log"
grep -i "cache-mover:" /var/log/syslog 2>/dev/null | tail -n 999 > "$cache_mover_log"

exit;
