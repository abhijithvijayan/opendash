#!/bin/sh
# A ten-year self-signed certificate for this server's address, and the line
# for the catalogue's updateSources. Rotating it means a catalogue update.
#   sh make-cert.sh 203.0.113.5            (or an IPv6 address)
set -eu
ip="$1"
case "$ip" in *:*) host="[$ip]" ;; *) host="$ip" ;; esac
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
  -subj "/CN=opendash-releases" -addext "subjectAltName=IP:$ip" \
  -keyout key.pem -out cert.pem 2>/dev/null
sha=$(openssl x509 -in cert.pem -outform der | openssl dgst -sha256 -r | cut -c1-64)
echo "{\"url\": \"https://$host/gh\", \"certSha256\": \"$sha\"}"
