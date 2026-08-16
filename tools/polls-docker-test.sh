#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_NAME="$(basename "$0")"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

CONTAINER="${POLLS_TEST_CONTAINER:-polls-nextcloud-local-3305}"
IMAGE="${POLLS_TEST_IMAGE:-nextcloud:33.0.5-apache}"
PORT="${POLLS_TEST_PORT:-8080}"
DATA_DIR="${POLLS_TEST_DATA_DIR:-${TMPDIR:-/tmp}/polls-nextcloud-local-3305-data}"
ADMIN_USER="${POLLS_TEST_ADMIN_USER:-admin}"
ADMIN_PASSWORD="${POLLS_TEST_ADMIN_PASSWORD:-polls-local-admin-3305}"
TEST_USER="${POLLS_TEST_USER:-polls-user}"
TEST_PASSWORD="${POLLS_TEST_USER_PASSWORD:-polls-local-user-3305}"

RESET_DATA=false
CREATE_DEMO_POLL=true
STOP_CONTAINER=false
REMOVE_DATA=false
ADD_AUTOCOMPLETE=false

usage() {
	cat <<EOF
Usage: $SCRIPT_NAME [options]

Create or refresh an isolated local Nextcloud test instance with the locally
built Polls app installed in custom_apps. Existing polls are preserved.

Options:
  --reset-data             Remove the test container and its complete data dir
  --stop                   Stop the test container and preserve its data
  --remove-data            With --stop, also remove the complete data dir
  --add-autocomplete       Print completion code for the current Bash or Zsh
  --nodemopoll             Do not create the hourly demo poll
  --container NAME         Docker container name
  --image IMAGE            Nextcloud image (default: $IMAGE)
  --port PORT              Host port (default: $PORT)
  --data-dir DIR           Persistent Nextcloud data directory
  --admin-password PASS    Local admin password
  --user-password PASS     Second user's password
  -h, --help               Show this help
  --completion bash|zsh    Print shell completion code

Environment equivalents:
  POLLS_TEST_CONTAINER, POLLS_TEST_IMAGE, POLLS_TEST_PORT,
  POLLS_TEST_DATA_DIR, POLLS_TEST_ADMIN_USER, POLLS_TEST_ADMIN_PASSWORD,
  POLLS_TEST_USER, POLLS_TEST_USER_PASSWORD

Examples:
  $SCRIPT_NAME --reset-data
  $SCRIPT_NAME --nodemopoll
  eval "\$( $SCRIPT_NAME --completion bash )"
  source <( $SCRIPT_NAME --completion zsh )
EOF
}

die() {
	echo "Error: $*" >&2
	exit 1
}

log() {
	echo "==> $*"
}

completion() {
	case "$1" in
		bash)
			cat <<'EOF'
_polls_docker_test_complete() {
    local cur="${COMP_WORDS[COMP_CWORD]}"
	    local opts="--reset-data --stop --remove-data --add-autocomplete --nodemopoll --container --image --port --data-dir --admin-password --user-password --help --completion"
    COMPREPLY=( $(compgen -W "$opts" -- "$cur") )
}
complete -F _polls_docker_test_complete polls-docker-test.sh
EOF
			;;
		zsh)
			cat <<'EOF'
#compdef polls-docker-test.sh
_polls_docker_test() {
  _arguments \
    '--reset-data[remove the test container and complete data directory]' \
    '--stop[stop the test container and preserve its data]' \
    '--remove-data[with --stop, remove the complete data directory]' \
    '--add-autocomplete[load completion into the current Bash or Zsh shell]' \
    '--nodemopoll[skip creation of the demo poll]' \
    '--container=[Docker container name]:container name' \
    '--image=[Nextcloud image]:image' \
    '--port=[host port]:port' \
    '--data-dir=[persistent data directory]:directory' \
    '--admin-password=[local admin password]:password' \
    '--user-password=[second user password]:password' \
    '(-h --help)'{-h,--help}'[show help]' \
    '--completion=[print completion code]:shell:(bash zsh)'
}
compdef _polls_docker_test polls-docker-test.sh tools/polls-docker-test.sh
EOF
			;;
		*) die "completion shell must be bash or zsh" ;;
	esac
}

while (($#)); do
	case "$1" in
		-h|--help) usage; exit 0 ;;
		--reset|--reset-data) RESET_DATA=true ;;
		--stop) STOP_CONTAINER=true ;;
		--remove-data) REMOVE_DATA=true ;;
		--add-autocomplete) ADD_AUTOCOMPLETE=true ;;
		--nodemopoll) CREATE_DEMO_POLL=false ;;
		--container) (($# >= 2)) || die "--container requires a value"; CONTAINER="$2"; shift ;;
		--image) (($# >= 2)) || die "--image requires a value"; IMAGE="$2"; shift ;;
		--port) (($# >= 2)) || die "--port requires a value"; PORT="$2"; shift ;;
		--data-dir) (($# >= 2)) || die "--data-dir requires a value"; DATA_DIR="$2"; shift ;;
		--admin-password) (($# >= 2)) || die "--admin-password requires a value"; ADMIN_PASSWORD="$2"; shift ;;
		--user-password) (($# >= 2)) || die "--user-password requires a value"; TEST_PASSWORD="$2"; shift ;;
		--completion) (($# >= 2)) || die "--completion requires bash or zsh"; completion "$2"; exit 0 ;;
		*) die "unknown option: $1 (use --help)" ;;
	esac
	shift
	done

if $ADD_AUTOCOMPLETE; then
	CURRENT_SHELL="${SHELL##*/}"
	case "$CURRENT_SHELL" in
		bash|zsh) completion "$CURRENT_SHELL" ;;
		*) die "--add-autocomplete supports bash and zsh; current shell is $CURRENT_SHELL" ;;
	esac
	exit 0
fi

command -v docker >/dev/null || die "docker is required"
command -v curl >/dev/null || die "curl is required"
command -v jq >/dev/null || die "jq is required"
command -v rsync >/dev/null || die "rsync is required"
command -v tar >/dev/null || die "tar is required"
[[ -x "$REPO_ROOT/node_modules/.bin/vite" ]] || die "run npm install first: node_modules/.bin/vite is missing"
[[ -d "$REPO_ROOT/vendor" ]] || die "Composer vendor directory is missing"

if [[ "$DATA_DIR" != /* ]]; then
	DATA_DIR="$PWD/$DATA_DIR"
fi

clear_data_dir() {
	if [[ -d "$DATA_DIR" ]]; then
		# Nextcloud owns files in the bind mount as www-data. Use a disposable
		# root container so reset also works when the host user cannot unlink them.
		docker run --rm --user 0 --entrypoint /bin/sh \
			-v "$DATA_DIR:/var/www/html" "$IMAGE" \
			-c 'find /var/www/html -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +'
	fi
}

if $STOP_CONTAINER || $REMOVE_DATA; then
	if $REMOVE_DATA; then
		log "Stopping and removing local container and data directory"
		docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
		[[ "$DATA_DIR" != "/" && "$DATA_DIR" != "$HOME" && "$DATA_DIR" != "$REPO_ROOT" ]] \
			|| die "refusing to remove a broad data directory: $DATA_DIR"
		clear_data_dir
	else
		log "Stopping local container and preserving data"
		docker stop "$CONTAINER" >/dev/null 2>&1 || true
	fi
	exit 0
fi

if $RESET_DATA; then
	[[ "$DATA_DIR" != "/" && "$DATA_DIR" != "$HOME" && "$DATA_DIR" != "$REPO_ROOT" ]] \
		|| die "refusing to reset a broad data directory: $DATA_DIR"
	log "Removing local container and data directory"
	docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
	clear_data_dir
fi

mkdir -p "$DATA_DIR"

if ! docker inspect "$CONTAINER" >/dev/null 2>&1; then
	log "Starting $IMAGE as $CONTAINER"
	docker run -d \
		--name "$CONTAINER" \
		-p "127.0.0.1:${PORT}:80" \
		-v "$DATA_DIR:/var/www/html" \
		-e NEXTCLOUD_ADMIN_USER="$ADMIN_USER" \
		-e NEXTCLOUD_ADMIN_PASSWORD="$ADMIN_PASSWORD" \
		-e SQLITE_DATABASE=nextcloud \
		"$IMAGE" >/dev/null
elif [[ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER")" != true ]]; then
	log "Starting existing container $CONTAINER"
	docker start "$CONTAINER" >/dev/null
fi

log "Waiting for Nextcloud"
for attempt in {1..40}; do
	if docker exec "$CONTAINER" php occ status >/dev/null 2>&1; then
		break
	fi
	((attempt == 40)) && die "Nextcloud did not become ready"
	sleep 3
done

log "Building the local Polls app"
"$REPO_ROOT/node_modules/.bin/vite" --mode production build >/dev/null
PACKAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/polls-package.XXXXXX")"
ARCHIVE="${TMPDIR:-/tmp}/polls-local-$(date +%Y%m%d-%H%M%S).tar.gz"
trap 'rm -rf -- "$PACKAGE_DIR"' EXIT
mkdir -p "$PACKAGE_DIR/polls"
rsync -zr --no-owner --no-group --no-perms \
	--files-from="$REPO_ROOT/sync_list.txt" --exclude='vendor/bin' \
	"$REPO_ROOT/" "$PACKAGE_DIR/polls/"
tar -czf "$ARCHIVE" -C "$PACKAGE_DIR/polls" .

log "Installing custom Polls app"
docker exec "$CONTAINER" php occ app:disable polls >/dev/null 2>&1 || true
docker cp "$ARCHIVE" "$CONTAINER:/tmp/polls-local.tar.gz"
docker exec "$CONTAINER" sh -c '
	set -eu
	mkdir -p /var/www/html/custom_apps/polls.next
	rm -rf /var/www/html/custom_apps/polls.next/*
	tar -xzf /tmp/polls-local.tar.gz -C /var/www/html/custom_apps/polls.next
	chown -R www-data:www-data /var/www/html/custom_apps/polls.next
	stamp=$(date +%Y%m%d-%H%M%S)
	if [ -d /var/www/html/custom_apps/polls ]; then
		mv /var/www/html/custom_apps/polls "/var/www/html/custom_apps/polls.previous.$stamp"
	fi
	mv /var/www/html/custom_apps/polls.next /var/www/html/custom_apps/polls
'
docker exec "$CONTAINER" php occ app:enable --force polls >/dev/null
APP_PATH="$(docker exec "$CONTAINER" php occ app:getpath polls)"
[[ "$APP_PATH" == /var/www/html/custom_apps/polls ]] || die "Polls is not loaded from custom_apps: $APP_PATH"

ensure_user() {
	local user_id="$1" password="$2" display_name="$3"
	if ! docker exec "$CONTAINER" php occ user:info "$user_id" >/dev/null 2>&1; then
		docker exec -e OC_PASS="$password" "$CONTAINER" php occ user:add \
			--password-from-env --display-name="$display_name" "$user_id" >/dev/null
	fi
}

log "Ensuring test users exist"
ensure_user "$ADMIN_USER" "$ADMIN_PASSWORD" "Polls Test Admin"
ensure_user "$TEST_USER" "$TEST_PASSWORD" "Polls Test User"

if $CREATE_DEMO_POLL; then
	command -v date >/dev/null || die "date is required"
	MONDAY="$(date -d 'next monday' +%F)"
	POLL_YEAR="$(date -d "$MONDAY" +%G)"
	POLL_WEEK="$(date -d "$MONDAY" +%V)"
	POLL_TITLE="test-poll-${POLL_YEAR}-${POLL_WEEK}"
	BASE_URL="http://127.0.0.1:${PORT}"
	API_URL="$BASE_URL/ocs/v2.php/apps/polls/api/v1.0"

	POLL_ID="$(curl -fsS -u "$ADMIN_USER:$ADMIN_PASSWORD" \
		-H 'OCS-APIRequest: true' -H 'Accept: application/json' \
		"$API_URL/polls" | jq -r --arg title "$POLL_TITLE" --arg owner "$ADMIN_USER" \
		'.ocs.data.polls[]? | select(.configuration.title == $title and .owner.userId == $owner) | .id' | head -n1)"
	if [[ -n "$POLL_ID" ]]; then
		OPTION_COUNT="$(curl -fsS -u "$ADMIN_USER:$ADMIN_PASSWORD" \
			-H 'OCS-APIRequest: true' -H 'Accept: application/json' \
			"$API_URL/poll/$POLL_ID" | jq '.ocs.data.options | length')"
		if [[ "$OPTION_COUNT" == 120 ]]; then
			log "Reusing $POLL_TITLE ($POLL_ID) with 120 existing options"
		else
			POLL_ID=''
		fi
	fi

	if [[ -z "$POLL_ID" ]]; then
		log "Creating $POLL_TITLE with 120 hourly options"
		POLL_RESPONSE="$(curl -fsS -u "$ADMIN_USER:$ADMIN_PASSWORD" \
			-H 'OCS-APIRequest: true' -H 'Accept: application/json' \
			-H 'Content-Type: application/json' \
			-d "$(jq -nc --arg title "$POLL_TITLE" \
				'{type:"datePoll", title:$title, votingVariant:"simple"}')" \
			"$API_URL/poll")"
		POLL_ID="$(jq -r '.ocs.data.poll.id // empty' <<<"$POLL_RESPONSE")"
		[[ -n "$POLL_ID" ]] || die "Poll creation failed: $POLL_RESPONSE"
		CREATE_OPTIONS=true
	else
		CREATE_OPTIONS=false
	fi
	curl -fsS -u "$ADMIN_USER:$ADMIN_PASSWORD" \
		-H 'OCS-APIRequest: true' -H 'Accept: application/json' \
		-H 'Content-Type: application/json' -X PUT \
		-d '{"pollConfiguration":{"forcedDisplayMode":"grid-view"}}' \
		"$API_URL/poll/$POLL_ID" >/dev/null

	if $CREATE_OPTIONS; then
		for day_offset in 0 1 2 3 4; do
			DAY="$(date -d "$MONDAY +${day_offset} day" +%F)"
			for hour in {0..23}; do
				TIMESTAMP="$(date -d "$DAY $hour:00:00" +%s)"
				OPTION_TEXT="$DAY $(printf '%02d:00' "$hour")"
				curl -fsS -u "$ADMIN_USER:$ADMIN_PASSWORD" \
					-H 'OCS-APIRequest: true' -H 'Accept: application/json' \
					-H 'Content-Type: application/json' \
					-d "$(jq -nc --arg text "$OPTION_TEXT" --argjson timestamp "$TIMESTAMP" \
						'{option:{text:$text,timestamp:$timestamp,isoDuration:"PT1H"}}')" \
					"$API_URL/poll/$POLL_ID/option" >/dev/null
			done
		done
	fi
	log "Demo poll created: $BASE_URL/apps/polls/vote/$POLL_ID"
else
	log "Skipping demo poll (--nodemopoll)"
fi

cat <<EOF

Local Nextcloud is ready:
  URL:      http://127.0.0.1:${PORT}/apps/polls/
  admin:    ${ADMIN_USER}
  user:     ${TEST_USER}
  container: ${CONTAINER}
  app path: ${APP_PATH}
  archive:  ${ARCHIVE}
EOF
