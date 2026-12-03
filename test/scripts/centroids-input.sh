#!/usr/bin/env bash
set -eu -o pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
camera=(--x-resolution 1024 --y-resolution 1024 --fov 20)
input=(./lost pipeline --centroids - "${camera[@]}")

reject() {
    if "$@" > "$tmp/error" 2>&1; then
        echo "Unexpected success: $*" >&2
        exit 1
    fi
}

for row in 'word' '12' '1 2 nan' '0 8 -0.1' '1025 10' '1 2 3 4' '1.2.3' '# empty'; do
    reject "${input[@]}" <<< "$row"
    grep -Fq 'ERROR:' "$tmp/error"
done
for flags in '--png image.png' '--image-dir .' '--generate 1' '--centroid-algo cog'; do
    read -ra args <<< "$flags"
    reject "${input[@]}" "${args[@]}" <<< '10 10'
    grep -Fq -- '--centroids' "$tmp/error"
done
reject ./lost pipeline --centroids - --x-resolution 4 <<< '1 1'
grep -Fq -- '--y-resolution' "$tmp/error"
reject "${input[@]}" --plot-output /dev/null <<< '10 10'
grep -Fq -- '--plot-output' "$tmp/error"

# The brightest two retain their input order and fractional pixel coordinates.
printf '# sample\n1 2\n3.25 4 2.5 # bright\n\n5 6 2.25\r\n' |
    "${input[@]}" --centroid-filter-brightest 2 --centroid-mag-filter 2.1 --print-actual-centroids > "$tmp/filtered"
grep -Fxq 'num_actual_centroids 2' "$tmp/filtered"
grep -Fxq 'actual_centroid_0_x 3.25' "$tmp/filtered"
grep -Fxq 'actual_centroid_1_y 6' "$tmp/filtered"

# Export a generated sky and solve its coordinates as independent measurements.
./lost pipeline --generate 1 --generate-centroids-only --fov 20 \
    --generate-ra 88 --generate-de 7 --generate-roll 15 --generate-seed 394859 \
    --print-input-centroids "$tmp/centroids"
# Convert catalog magnitudes to relative flux for the optional brightness column.
awk 'NR == FNR {split($0, star, "|"); flux[star[3]+0] = 10^(-0.4 * star[5]); next}
     /_x / {x=$2} /_y / {y=$2} /_id / {print x, y, flux[$2+0]}' \
    "${LOST_BSC_PATH:-bright-star-catalog.tsv}" "$tmp/centroids" > "$tmp/stars.xy"
./lost database --max-stars 5000 --kvector --tetra --tetra-max-fov 25 --tetra-pattern-stars-per-fov 6 --output "$tmp/db.dat"
for algo in py tetra; do
    ./lost pipeline --centroids "$tmp/stars.xy" "${camera[@]}" --database "$tmp/db.dat" \
        --star-id-algo "$algo" --attitude-algo dqm --print-attitude > "$tmp/attitude"
    awk '$1 == "attitude_known" {known=$2}
         $1 == "attitude_ra" {ra=($2 > 87.9 && $2 < 88.1)}
         $1 == "attitude_de" {de=($2 > 6.9 && $2 < 7.1)}
         $1 == "attitude_roll" {roll=($2 > 14.9 && $2 < 15.1)}
         END {exit !(known && ra && de && roll)}' "$tmp/attitude"
done
