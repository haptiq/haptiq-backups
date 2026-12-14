#!/bin/bash

# =============================================================
#
# Haptiq Backups
#
# Creates encrypted WordPress backups using restic and stores
# them on an external storage server.
#
# Version: 0.3.0
#
# Copyright (C) 2026 Claudio Rimann / Haptiq GmbH
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
# 
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
# 
# You should have received a copy of the GNU General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.
# 
# =============================================================


# =============================================================
# Set default variables
# =============================================================
SCRIPT_VERSION="0.3.0"
PATH=$PATH:~/bin:/usr/local/bin:/usr/bin:/bin:/opt/share/bin
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SITES="$HOME/.config/haptiq-backups"
LOG_FILE="${LOG_FILE:-$HOME/logs/haptiq-backup.log}"
LOG_LEVEL=$(echo "${LOG_LEVEL:-info}" | tr '[:upper:]' '[:lower:]')
LOG_MAX_SIZE="${LOG_MAX_SIZE:-5M}"
LOG_KEEP="${LOG_KEEP:-5}"

# Create log directory if it doesn't exist
mkdir -p "$(dirname "$LOG_FILE")"


# =============================================================
# Map a log level name to a numeric value
#
# Lower values are more important. Returns 1 for unknown levels.
# =============================================================
log_level_value() {
	case "$1" in
		error) echo 1 ;;
		info)  echo 2 ;;
		debug) echo 3 ;;
		*)     return 1 ;;
	esac
}


# =============================================================
# Logging function with timestamps
#
# Usage: log <error|info|debug> "message"
# Messages above the configured LOG_LEVEL are discarded.
# =============================================================
log() {
	local level_value
	level_value=$(log_level_value "$1") || level_value=2
	shift

	if [ "$level_value" -gt "$LOG_LEVEL_VALUE" ]; then
		return 0
	fi

	echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}


# =============================================================
# Convert a size like 500K, 5M or 1G into bytes
# =============================================================
size_to_bytes() {
	local size
	size=$(echo "$1" | tr '[:lower:]' '[:upper:]')

	if [[ ! "$size" =~ ^([0-9]+)([KMG]?)B?$ ]]; then
		return 1
	fi

	local number="${BASH_REMATCH[1]}"
	case "${BASH_REMATCH[2]}" in
		K) echo $((number * 1024)) ;;
		M) echo $((number * 1024 * 1024)) ;;
		G) echo $((number * 1024 * 1024 * 1024)) ;;
		*) echo "$number" ;;
	esac
}


# =============================================================
# Rotate the log file
#
# If the log file exceeds LOG_MAX_SIZE, it gets rotated
# (.log → .log.1 → … → .log.$LOG_KEEP) and the oldest
# one is deleted. Works without root or logrotate.
# =============================================================
rotate_log() {
	if [[ ! -f "$LOG_FILE" ]]; then
		return 0
	fi

	local size
	size=$(wc -c < "$LOG_FILE" | tr -d ' ')
	if [ "$size" -lt "$LOG_MAX_BYTES" ]; then
		return 0
	fi

	# Delete the oldest log, plus any leftovers from a previously higher LOG_KEEP
	local rotated_file
	for rotated_file in "$LOG_FILE".*; do
		local suffix="${rotated_file##*.}"
		if [[ "$suffix" =~ ^[0-9]+$ ]] && [ "$suffix" -ge "$LOG_KEEP" ]; then
			rm -f "$rotated_file"
		fi
	done

	# Shift the remaining logs up by one
	local i
	for (( i = LOG_KEEP - 1; i >= 1; i-- )); do
		if [[ -f "$LOG_FILE.$i" ]]; then
			mv "$LOG_FILE.$i" "$LOG_FILE.$((i + 1))"
		fi
	done

	if [ "$LOG_KEEP" -gt 0 ]; then
		mv "$LOG_FILE" "$LOG_FILE.1"
	else
		rm -f "$LOG_FILE"
	fi
}


# =============================================================
# Validate log settings and rotate the log file if needed
# =============================================================
if ! LOG_LEVEL_VALUE=$(log_level_value "$LOG_LEVEL"); then
	LOG_LEVEL_VALUE=2
	log info "Warning: Invalid LOG_LEVEL '$LOG_LEVEL', using 'info'"
	LOG_LEVEL="info"
fi

if ! LOG_MAX_BYTES=$(size_to_bytes "$LOG_MAX_SIZE"); then
	log info "Warning: Invalid LOG_MAX_SIZE '$LOG_MAX_SIZE', using '5M'"
	LOG_MAX_SIZE="5M"
	LOG_MAX_BYTES=$(size_to_bytes "$LOG_MAX_SIZE")
fi

if [[ ! "$LOG_KEEP" =~ ^[0-9]+$ ]]; then
	log info "Warning: Invalid LOG_KEEP '$LOG_KEEP', using '5'"
	LOG_KEEP=5
fi

rotate_log


# =============================================================
# Fix hostnames to be consistent
#
# Fixes issue where hostnames differ on macOS, depending
# on the connected network and other variables.
# =============================================================
if command -v scutil &> /dev/null; then
	# macOS: use LocalHostName, which is consistent
	HOSTNAME=$(scutil --get LocalHostName)
else
	# Linux etc: use the standard hostname
	HOSTNAME=$(hostname)
fi
export RESTIC_HOST="$HOSTNAME"


# =============================================================
# Detect GNU vs BSD date for cross-platform compatibility
# =============================================================
if date -d "2021-01-01" >/dev/null 2>&1; then
	IS_GNU_DATE=true
else
	IS_GNU_DATE=false
fi


# =============================================================
# Get current timestamp for date calculations
# =============================================================
now=$(date +%s)


# =============================================================
# Cross-platform date wrapper function
#
# Usage: 
#   date_compat "@timestamp" "+%Y-%m-%d"     – Convert timestamp to date
#   date_compat "2023-12-25" "+%s"           – Convert date string to timestamp  
#   date_compat "2023-12-25 10:30:00" "+%s"  – Convert datetime string to timestamp
#   date_compat "+%-m"                       – Get current month without leading zero
# =============================================================
date_compat() {
	local input="$1"
	local format="$2"
	
	if $IS_GNU_DATE; then
		if [[ "$input" == +* ]]; then
			# Format-only call (no input date)
			date "$input"
		else
			# Input date provided
			date -d "$input" "$format"
		fi
	else
		# BSD date (macOS)
		if [[ "$input" == +* ]]; then
			# Format-only call - handle %-m, %-d, %-H, %-M format specifiers
			local fmt="$input"
			if [[ "$fmt" == *"%-m"* ]]; then
				date +%m | sed 's/^0*//'
			elif [[ "$fmt" == *"%-d"* ]]; then
				date +%d | sed 's/^0*//'
			elif [[ "$fmt" == *"%-H"* ]]; then
				date +%H | sed 's/^0*//'
			elif [[ "$fmt" == *"%-M"* ]]; then
				date +%M | sed 's/^0*//'
			else
				date "$fmt"
			fi
		elif [[ "$input" == @* ]]; then
			# Timestamp input (@1234567890)
			local timestamp="${input#@}"
			if [[ "$format" == *"%-"* ]]; then
				# Handle %-m, %-d format specifiers
				if [[ "$format" == *"%-m"* ]]; then
					date -r "$timestamp" +%m | sed 's/^0*//'
				elif [[ "$format" == *"%-d"* ]]; then
					date -r "$timestamp" +%d | sed 's/^0*//'
				else
					date -r "$timestamp" "$format"
				fi
			else
				date -r "$timestamp" "$format"
			fi
		else
			# Date string input
			if [[ "$input" == *" "* ]]; then
				# DateTime format: "2023-12-25 10:30:00"
				date -j -f "%Y-%m-%d %H:%M:%S" "$input" "$format" 2>/dev/null
			else
				# Date format: "2023-12-25"
				date -j -f "%Y-%m-%d" "$input" "$format" 2>/dev/null
			fi
		fi
	fi
}


# =============================================================
# Setup Restic Repository
#
# Makes sure the restic repository exists on the backup
# storage server, and if not, initializes a new one.
# =============================================================
setup_restic_repository() {
	log debug "Checking restic repository setup for $SITE_DOMAIN..."

	# Check if repository exists and is accessible
	log debug "Checking restic repository at $RESTIC_REPOSITORY_REMOTE"
	if restic cat config --repo="$RESTIC_REPOSITORY_REMOTE" &>/dev/null; then
		log debug "Restic repository exists and is accessible"
		return 0
	else
		# More specific error handling (optional)
		log info "Repository check failed - could be:"
		log info "  - Repository doesn't exist"
		log info "  - Wrong password (RESTIC_PASSWORD)"
		log info "  - Connection issues"
		log info "Attempting to initialize..."
	fi

	# Repository doesn't exist - initialize it
	if restic init --repo="$RESTIC_REPOSITORY_REMOTE"; then
		log info "Backup Repository initialized for $SITE_DOMAIN"
		return 0
	else
		log error "Error: Failed to initialize restic repository for $SITE_DOMAIN"
		return 1
	fi
}


# =============================================================
# Export the database using WP-CLI
# =============================================================
export_db() {
	log debug "Exporting database"
	wp db export "/tmp/$SITE_DOMAIN.sql" --path="$SITE_PATH" --add-drop-table --single-transaction
}


# =============================================================
# Run backup
# =============================================================
run_backup() {
	log info "Processing $SITE_DOMAIN backup"

	if ! setup_restic_repository; then
		log error "Error: Could not set up restic repository for $SITE_DOMAIN"
		log error "Skipping backup for this site"
		log error "------"
		return 1
	fi

	# Create database export
	log info "Exporting database for $SITE_DOMAIN"
	if ! export_db; then
		log error "Error: Database export failed for $SITE_DOMAIN"
		log error "Skipping backup for this site"
		log error "------"
		return 1
	fi

	# Run the backup (this will backup both the site files & exported database)
	if restic backup "$SITE_PATH" "/tmp/$SITE_DOMAIN.sql" --repo="$RESTIC_REPOSITORY_REMOTE" --tag "v=$SCRIPT_VERSION"; then
		log info "Backup for $SITE_DOMAIN completed successfully"
	else
		log error "Error: Backup failed for $SITE_DOMAIN"
		return 1
	fi

	# Remove the exported database file
	if rm "/tmp/$SITE_DOMAIN.sql"; then
		log debug "Temporary database dump file for $SITE_DOMAIN removed"
	else
		log info "Warning: Could not remove temporary database dump file for $SITE_DOMAIN"
	fi

	log info "Backup for $SITE_DOMAIN completed."
	log info "------"

	return 0
}


# =============================================================
# Remove old backups
#
# Deletes old backups according to the retention rules
# =============================================================
remove_old_backups() {
	log info "Processing old backups for $SITE_DOMAIN"

	# Use config values if set, otherwise use defaults
	KEEP_YEARLY="${KEEP_YEARLY:-}"
	KEEP_MONTHLY="${KEEP_MONTHLY:-3}"
	KEEP_WEEKLY="${KEEP_WEEKLY:-4}"
	KEEP_DAILY="${KEEP_DAILY:-7}"
	KEEP_HOURLY="${KEEP_HOURLY:-24}"
	KEEP_LAST="${KEEP_LAST:-10}"

	# Build the restic keep arguments
	KEEP_ARGS=""
	[[ -n "$KEEP_YEARLY" ]] && KEEP_ARGS="$KEEP_ARGS --keep-yearly $KEEP_YEARLY"
	[[ -n "$KEEP_MONTHLY" ]] && KEEP_ARGS="$KEEP_ARGS --keep-monthly $KEEP_MONTHLY"
	[[ -n "$KEEP_WEEKLY" ]] && KEEP_ARGS="$KEEP_ARGS --keep-weekly $KEEP_WEEKLY"
	[[ -n "$KEEP_DAILY" ]] && KEEP_ARGS="$KEEP_ARGS --keep-daily $KEEP_DAILY"
	[[ -n "$KEEP_HOURLY" ]] && KEEP_ARGS="$KEEP_ARGS --keep-hourly $KEEP_HOURLY"
	[[ -n "$KEEP_LAST" ]] && KEEP_ARGS="$KEEP_ARGS --keep-last $KEEP_LAST"
	
	restic forget --repo="$RESTIC_REPOSITORY_REMOTE" --prune $KEEP_ARGS
	
	log info "Old backups have been removed"

	# Clean up old cache directories
	log debug "Cleaning up old cache directories..."
	restic cache --cleanup --repo="$RESTIC_REPOSITORY_REMOTE" 2>/dev/null || true
}


# =============================================================
# Get the date of last schedule
#
# Calculates when the last backup should have run based on
# the provided cron-like schedule.
# =============================================================
get_last_schedule_time() {

	# Parse our cron-like schedule fields
	set -f # disables glob expansion to avoid conflicts with * characters
	set -- $SCHEDULE
	set +f
	local min_field="$1"
	local hour_field="$2"
	local day_field="$3"
	local month_field="$4"
	local weekday_field="$5"

	# Current date components
	local today_year=$( date +%Y )
	local today_month=$( date_compat "+%-m" )
	local today_day=$( date_compat "+%-d" )
	local today_weekday=$( date +%w )

	# Variables for our target date
	local target_year="$today_year"
	local target_month="$today_month"
	local target_day="$today_day"

	# STEP 1: Check Weekday
	local weekday_target_date=""
	if [ "$weekday_field" != "*" ]; then
		local target_weekday="$weekday_field"
		local days_back
		
		log debug "target_weekday='$target_weekday' today_weekday='$today_weekday' weekday_field='$weekday_field'" >&2
		if [ "$target_weekday" -eq "$today_weekday" ]; then
			days_back=0
		else
			days_back=$(( (today_weekday - target_weekday + 7) % 7 ))
		fi
		
		# Calculate the weekday target date
		local days_back_seconds=$((days_back * 86400))
		local target_ts=$((now - days_back_seconds))
		weekday_target_date=$(date_compat "@$target_ts" "+%Y-%m-%d")
		local weekday_year=$(date_compat "$weekday_target_date" "+%Y")
		local weekday_month=$(date_compat "$weekday_target_date" "+%-m")
		local weekday_day=$(date_compat "$weekday_target_date" "+%-d")
	fi

	# STEP 2: Check Month
	if [ "$month_field" = "*" ]; then
		target_month="$today_month"
	else
		target_month="$month_field"
	fi

	# STEP 3: Check Day
	if [ "$day_field" = "*" ]; then
		target_day="$today_day"
	else
		target_day="$day_field"
	fi

	# STEP 4: Join together last_schedule target date
	# Build the date string
	local target_date_str="${target_year}-${target_month}-${target_day}"
	
	local target_date_str=$(printf "%04d-%02d-%02d" "$target_year" "$target_month" "$target_day")
	local today_date=$(date +%Y-%m-%d)

	# String comparison works because YYYY-MM-DD is sortable
	if [[ "$target_date_str" > "$today_date" ]]; then
		target_year=$((target_year - 1))
		target_date_str=$(printf "%04d-%02d-%02d" "$target_year" "$target_month" "$target_day")
	fi

	# STEP 5: Check which is the newest (weekday vs date-based)
	local final_date
	if [ -n "$weekday_target_date" ]; then
		# We have both a weekday constraint and date constraint
		local weekday_ts=$(date_compat "$weekday_target_date" "+%s")
		target_date=$(date_compat "$target_date_str" "+%s")
		
		# Use the one that is most recent
		if [ "$weekday_ts" -ge "$target_date" ]; then
			final_date="$weekday_target_date"
		else
			final_date="$target_date_str"
		fi
	else
		final_date="$target_date_str"
	fi

	# Now add the time component (hour:minute)
	local target_hour="$hour_field"
	local target_min="$min_field"
	
	# Handle wildcards and step values for time
	if [ "$target_hour" = "*" ]; then
		target_hour=$(date_compat "@$now" "+%-H")
	fi

	if [ "$target_min" = "*" ]; then
		target_min=$(date_compat "@$now" "+%-M")
	elif [[ "$target_min" =~ ^\*/([0-9]+)$ ]]; then
		# Handle */15 style
		local step="${BASH_REMATCH[1]}"
		local now_min=$(date_compat "@$now" "+%-M")
		target_min=$(( (now_min / step) * step ))
	fi

	# Build final timestamp
	local final_datetime="${final_date} ${target_hour}:${target_min}:00"
	local final_ts=$(date_compat "$final_datetime" "+%s")
	
	# If the calculated time is in the future, we need to go back
	if [ "$final_ts" -gt "$now" ]; then
		# Go back based on the schedule pattern
		if [ "$weekday_field" != "*" ]; then
			# Weekly schedule - go back 7 days
			final_ts=$((final_ts - 604800))  # 7 days in seconds
		elif [ "$day_field" != "*" ]; then
			# Monthly schedule - go back ~1 month (30 days)
			final_ts=$((final_ts - 2592000))  # 30 days in seconds
		else
			# Daily schedule - go back 1 day
			final_ts=$((final_ts - 86400))  # 1 day in seconds
		fi
	fi
	
	echo "$final_ts"
}


# =============================================================
# Check if the backup should run now
# 
# Compares time of last backup with time of last schedule
# to theck if there was a backup since last schedule.
# =============================================================
should_run_backup() {
	# Check last backup lockfile
	local last_backup_file="/tmp/.last_backup-${SITE_DOMAIN}"
	
	# Get last scheduled time
	local last_schedule=$(get_last_schedule_time "$SCHEDULE")
	
	# Get last actual backup time from lockfile if available
	local last_backup
	if [ -f "$last_backup_file" ]; then
		last_backup=$(cat "$last_backup_file")
	else
		# Get last backup time from restic, if no lockfile was found
		local restic_output=$(restic snapshots --repo="$RESTIC_REPOSITORY_REMOTE" --latest 1)
		local restic_time=""
		
		# Extract datetime from restic output (format: YYYY-MM-DD HH:MM:SS)
		if [[ "$restic_output" =~ [0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}:[0-9]{2} ]]; then
			restic_time="${BASH_REMATCH[0]}"
			
			# Convert to timestamp
			if $IS_GNU_DATE; then
				last_backup=$(date -d "$restic_time" +%s 2>/dev/null)
			else
				# BSD date
				last_backup=$(date -j -f "%Y-%m-%d %H:%M:%S" "$restic_time" +%s 2>/dev/null)
			fi
		fi

		# If still not found, use epoch 0
		last_backup="${last_backup:-0}"
		
		# Write lockfile to cache the result
		echo "$last_backup" > "$last_backup_file"
	fi
	
	# Safety check for empty values
	if [[ -z "$last_schedule" || -z "$last_backup" ]]; then
		log error "Error: Empty timestamp values for $SITE_DOMAIN - last_schedule='$last_schedule' last_backup='$last_backup'"
		return 1
	fi

	# Check if the last scheduled time is after the last backup
	if [ "$last_schedule" -gt "$last_backup" ]; then
		log info "Backup for $SITE_DOMAIN is overdue! Running now..."

		# Check restic lockfile to avoid multiple backups running at once
		local LOCKS=$(restic list locks --repo="$RESTIC_REPOSITORY_REMOTE" --quiet)
		if [ -n "$LOCKS" ]; then
			log info "Lock detected for $SITE_DOMAIN. Checking if stale..."
			
			# Try to unlock stale locks (restic unlock only removes locks older than 30min by default)
			restic unlock --repo="$RESTIC_REPOSITORY_REMOTE" >/dev/null 2>&1
			
			# Check again if locks still exist after unlock attempt
			local LOCKS_AFTER=$(restic list locks --repo="$RESTIC_REPOSITORY_REMOTE" --quiet)
			if [ -z "$LOCKS_AFTER" ]; then
				log info "Removed stale lock. Proceeding with backup..."
			else
				log info "Active backup running for $SITE_DOMAIN. Skipping."
				return 1
			fi
		fi

		return 0
	else
		log debug "Backup for $SITE_DOMAIN is up to date. Skipping."
		return 1
	fi
}


# ===================================================
# Main Execution of the script
#
# Actually runs the whole script, looping through all site backups
# ===================================================
if [[ ! -d "$SITES" ]]; then
	log error "Error: Sites directory '$SITES' not found"
	exit 1
fi

# Number of sites where a backup was attempted during this run
BACKUPS_ATTEMPTED=0

for SITE in "$SITES"/*.env; do

	if [[ ! -f "$SITE" ]]; then
		log error "Error: No .env files found in $SITES"
		break
	fi

	log debug "Loading configuration from $(basename "$SITE")..."

	# Source environment file first, so all functions can access variables
	set -a
	source "$SITE"
	set +a

	# Check if required variables are set
	if [[ -z "$SITE_DOMAIN" || -z "$SITE_PATH" || -z "$RESTIC_REPOSITORY_REMOTE" ]]; then
		log error "Error: Missing required variables in $(basename "$SITE")"
		log error "Skipping this site..."
		continue
	fi

	# Check if backup should run for this site, and then run it
	if should_run_backup; then
		BACKUPS_ATTEMPTED=$((BACKUPS_ATTEMPTED + 1))
		if run_backup; then
			last_backup_file="/tmp/.last_backup-${SITE_DOMAIN}"
			date +%s > "$last_backup_file"
			remove_old_backups
		fi
	fi
done

# Only worth mentioning if something actually happened
if [ "$BACKUPS_ATTEMPTED" -gt 0 ]; then
	log info "All backups completed!"
else
	log debug "All backups completed!"
fi