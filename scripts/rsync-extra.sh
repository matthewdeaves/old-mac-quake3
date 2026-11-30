# shellcheck shell=bash
# rsync-extra.sh - sourced. rsync_extra <host> prints the extra rsync flags the
# host needs: Panther (10.3) ships rsync 2.5.x, which only speaks protocol 29.
# The OS comes from the fleet table (shared fleet-hosts.sh --os); no table or
# no entry means no extra flags.
rsync_extra() {
	case "$("$(dirname "${BASH_SOURCE[0]}")/shared.sh" fleet-hosts.sh --os "$1" 2>/dev/null)" in
		10.3) echo "--protocol=29" ;;
	esac
}
