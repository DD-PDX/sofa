#!/bin/zsh --no-rcs
# shellcheck shell=bash
#
# Reset SOFA Cache
#
# Clears the shared SOFA feed cache used by every *-FACT.sh script in this
# folder, then re-seeds it with a complete, validated copy of the feed.
#
# Why re-seed instead of just deleting: the fact scripts download the feed
# with a 3-second cap and save the ETag at the same time. If that download is
# cut short, a truncated JSON is cached next to a valid ETag, so every later
# run gets "not modified" from the server and keeps the broken file forever.
# Every fact then fails with exit 1. Seeding here with a longer timeout, and
# keeping the ETag only when the JSON parses, stops the next fact run from
# repeating that race.
#
# Runs under bash or zsh (Addigy may invoke scripts with either). Run as root.
# Exit 0 = cache replaced with a feed that parses. Exit 1 = it did not.

export PATH="/usr/bin:/bin:/usr/sbin:/sbin"

cache_dir="/private/var/tmp/sofa"
json_cache="${cache_dir}/macos_data_feed.json"
etag_cache="${cache_dir}/macos_data_feed_etag.txt"
feed_url="https://sofafeed.macadmins.io/v1/macos_data_feed.json"
user_agent="SOFA-Addigy-ResetCache/1.0"

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: must run as root (the cache is root-owned)."
    exit 1
fi

# Report what was there, for the Addigy script output.
if [[ -f "$json_cache" ]]; then
    bytes=$(/usr/bin/stat -f%z "$json_cache")
    if /usr/bin/plutil -extract "UpdateHash" raw "$json_cache" >/dev/null 2>&1; then
        echo "Before : cached feed ${bytes} bytes, parsed OK"
    else
        echo "Before : cached feed ${bytes} bytes, DID NOT PARSE"
    fi
else
    echo "Before : no cached feed"
fi

/bin/rm -rf "$cache_dir"
/bin/mkdir -p "$cache_dir"
echo "Reset  : removed ${cache_dir}"

# Download to temp names first so a failed or partial download never lands
# in the paths the facts read.
tmp_json="${cache_dir}/.reset_feed.json"
tmp_etag="${cache_dir}/.reset_etag.txt"

if ! /usr/bin/curl --compressed --location --fail --silent --show-error \
        --max-time 60 --retry 2 --retry-delay 3 \
        --header "User-Agent: ${user_agent}" \
        --etag-save "$tmp_etag" \
        --output "$tmp_json" "$feed_url"; then
    /bin/rm -f "$tmp_json" "$tmp_etag"
    echo "Seed   : FAILED to download ${feed_url}"
    echo "         Cache left empty; the facts will try again on their next run."
    exit 1
fi

if ! /usr/bin/plutil -extract "UpdateHash" raw "$tmp_json" >/dev/null 2>&1; then
    bytes=$(/usr/bin/stat -f%z "$tmp_json")
    /bin/rm -f "$tmp_json" "$tmp_etag"
    echo "Seed   : downloaded ${bytes} bytes but it DOES NOT PARSE (proxy, filter or captive portal?)"
    echo "         Cache left empty; the facts will try again on their next run."
    exit 1
fi

/bin/mv "$tmp_json" "$json_cache"
# Some servers send no ETag; an empty file would make the facts skip the
# download path that saves one, so only keep it when it has content.
if [[ -s "$tmp_etag" ]]; then
    /bin/mv "$tmp_etag" "$etag_cache"
else
    /bin/rm -f "$tmp_etag"
fi

bytes=$(/usr/bin/stat -f%z "$json_cache")
latest=$(/usr/bin/plutil -extract "OSVersions.0.Latest.ProductVersion" raw "$json_cache" 2>/dev/null)
echo "Seed   : cached feed ${bytes} bytes, parses OK (latest macOS ${latest:-unknown})"
exit 0
