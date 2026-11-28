#!/usr/bin/env bash
set -euo pipefail

PUBLIC_IP_PART="$(curl -s -4 ifconfig.me | cut -d. -f1)"

get_hostname() {
    local cloud_provider public_ip

    cloud_provider="$(cloud-init query v1.cloud_name 2>/dev/null || true)"

    case "$cloud_provider" in
        "aws" | "azure" | "gcloud")
            public_ip="${TS_HOSTNAME}-$(sudo cloud-init query ds.meta_data.public_hostname)"
            ;;
        "maas")
            public_ip="${TS_HOSTNAME}-$(hostname).maas-${PUBLIC_IP_PART}"
            ;;
        "multipass")
            public_ip="${TS_HOSTNAME}.mshome.net-${PUBLIC_IP_PART}"
            ;;
        *)
            public_ip="$(hostname 2>/dev/null)-${PUBLIC_IP_PART}"
            ;;
    esac

    printf '%s\n' "$public_ip"
}
TS_HOSTNAME=$(get_hostname)

# tag:lerncloud Network
TS_AUTHKEY_ENC_B64='DsAgxUksI0En3QEJ/GBAJcP6leroC7s2UIp8bKsaz35fLSJnSDG/ruxwLtRNIYWxVC0mr4xNmutnBYt5Zwh63E52KoY61pldELakU3xduwfSOfff7qldU5m73iK4npcL2AAFWq6OJM2XoeVTz2fpEHENZngBWfaDuS54z4h/swXrD+XQOs9yUOdU+ugEHxursIYD/aZgSTz7DSBhkIFGANRJc37StuK9KWNoXhCVcqAsY50iuZLGDKCNE820auCFW4Za7LXjAZj1urjc2E3L2S/BzSTGWxs3iUbEkuQlZ8idNqhOiUac1k9cExD7+t39sn6FjIme1NNBNVaciyVx/w=='
SSH_KEY="${SSH_KEY:-$HOME/.ssh/id_rsa}"

[ -r "$SSH_KEY" ] || { echo "Fehler: SSH-Key nicht lesbar: $SSH_KEY" >&2; exit 0; }

TS_AUTHKEY="$(printf '%s' "$TS_AUTHKEY_ENC_B64" | base64 -d | openssl pkeyutl -decrypt -inkey "$SSH_KEY")"

[ -n "$TS_AUTHKEY" ] || { echo "Fehler: Authkey konnte nicht entschlüsselt werden" >&2; exit 0; }

curl -fsSL https://tailscale.com/install.sh | sh

sudo tailscale up --authkey="$TS_AUTHKEY" --hostname="$TS_HOSTNAME" --accept-routes=false --reset --advertise-tags=tag:lerncloud

unset TS_AUTHKEY



