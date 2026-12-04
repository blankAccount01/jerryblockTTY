#!/usr/bin/env bash

DATA="fusion_recipes.json"
MIN_VOL=1000
CACHE_TIMING=120
CACHE_PATH="/tmp/bazzar.json"

#refresh flag
need_refresh=0

if [[ "$1" == "--refresh" ]] || [[ ! -s "$CACHE_PATH" ]]; then
    need_refresh=1
else #fix for linux vs mac
    if stat -c %Y "$CACHE_PATH" >/dev/null 2>&1; then
        file_mtime=$(stat -c %Y "$CACHE_PATH")
    else
        file_mtime=$(stat -f %m "$CACHE_PATH")
    fi

    now=$(date +%s)
    if (( now - file_mtime >= CACHE_TIMING )); then
        need_refresh=1
    fi
fi

if ((need_refresh == 1)); then #call api
    echo "Refreshing data" >&2
    if curl -s -f "https://api.hypixel.net/v2/skyblock/bazaar" | jq -c '{products: (.products | with_entries(select(.key | contains("SHARD"))))}' > "${CACHE_PATH}.tmp" && [[ -s "${CACHE_PATH}.tmp" ]]; then
        mv "${CACHE_PATH}.tmp" "$CACHE_PATH"
    else
     rm -f "${CACHE_PATH}.tmp"
     echo "Fetching data failed, using old data" >&2
    fi
fi

jq -s -r --argjson min_vol "$MIN_VOL" ' 
    .[0].products as $bz |
    .[1].shards as $shards |
    .[1].recipes as $recipes | 

    def numberformat:
        round | tostring
        | capture("^(?<sign>-?)(?<digits>[0-9]+)$")
        | .sign + (
            .digits
            | split("")
            | reverse

            | [range(0; length; 3) as $i | .[$i:$i+3] | join("")]
            | join(" ")

            | split("") | reverse | join("")
          );

    ["OUTPUT", "QTY", "INPUT 1", "INPUT 2", "COST", "REVENUE", "PROFIT"],
    (
        [
            $recipes | to_entries[] as $output_stream
            | ($shards[$output_stream.key]) as $metainfo
            | ($bz[$metainfo.internal_id].quick_status) as $bzPricing
            | select(($bzPricing.sellPrice // 0) > 0 and ($bzPricing.sellMovingWeek // 0) >= $min_vol)

            |$output_stream.value | to_entries[] as $yeild_count
            |($yeild_count.key | tonumber) as $countNum
            | $yeild_count.value[] as $fusion_pair
            |select($fusion_pair[0] <= $fusion_pair[1])

            | ($shards[$fusion_pair[0]]) as $shard1
            | ($shards[$fusion_pair[1]]) as $shard2
            | ($bz[$shard1.internal_id].quick_status.buyPrice // 0) as $shard1_price
            | ($bz[$shard2.internal_id].quick_status.buyPrice // 0) as $shard2_price

            | select($shard1_price > 0 and $shard2_price > 0)
            | (($shard1_price * $shard1.fuse_amount)+ ($shard2_price * $shard2.fuse_amount)) as $cost
            | ($bzPricing.sellPrice * $countNum) as $moneyIN
            | ($moneyIN - $cost) as $profit

            | [
                $metainfo.name,
                $countNum,
                "\($shard1.name) x\($shard1.fuse_amount)",
                "\($shard2.name) x\($shard2.fuse_amount)",

                $cost,
                $moneyIN,
                $profit
                
            ]
        ]
        | sort_by(-.[6])[:24][]
        | .[4:7] |= map(numberformat)
        

    ) | @tsv
' "$CACHE_PATH" "$DATA" | column -t -s $'\t'
    
