#!/usr/bin/env bash

DATA="fusion_recipes.json"
MIN_VOL=1000
MIN_SELLCASH=50000000
CACHE_TIMING=120
CACHE_PATH="/tmp/bazzar.json"
INSTANT_BUY_VOL=0.05 #instant SELL/BUY priaces are based on weighted 2%
SHORT_LONG_FLAGE="short"

fetch_data(){
    #refresh flag
    local need_refresh=0
    local force_refresh=$1

    if [[ "$force_refresh" == "1" ]] || [[ ! -s "$CACHE_PATH" ]]; then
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
}


render_table(){
    jq -s -r \
        --argjson min_vol "$MIN_VOL" \
        --arg short_long "$SHORT_LONG_FLAGE" '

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

        def input_price($item):
            ($item.buyPrice // 0);

        def output_price($item):
            if $short_long == "short" then
                ($item.sellPrice // 0)
            else
                ($item.buyPrice // 0)
            end;

        def output_volume($item):
            if $short_long == "short" then
                ($item.buyMovingWeek // 0)
            else
                ($item.sellMovingWeek // 0)
            end;
 
        ["OUTPUT", "QTY", "INPUT 1", "INPUT 2", "COST", "REVENUE", "PROFIT"],
        (
            [
                $recipes | to_entries[] as $output_stream
                | ($shards[$output_stream.key]) as $metainfo
                | ($bz[$metainfo.internal_id].quick_status) as $bzPricing

                # Check output price and historical volume
                | select(
                    output_price($bzPricing) > 0
                    and output_volume($bzPricing) >= $min_vol
                )

                | $output_stream.value | to_entries[] as $yeild_count
                | ($yeild_count.key | tonumber) as $countNum
                | $yeild_count.value[] as $fusion_pair

                | select($fusion_pair[0] <= $fusion_pair[1])

                | ($shards[$fusion_pair[0]]) as $shard1
                | ($shards[$fusion_pair[1]]) as $shard2

                # Ingredient instant-buy prices
                | input_price($bz[$shard1.internal_id].quick_status) as $shard1_price
                | input_price($bz[$shard2.internal_id].quick_status) as $shard2_price

                | select($shard1_price > 0 and $shard2_price > 0)

                # Total ingredient cost
                | (
                    ($shard1_price * $shard1.fuse_amount)
                    + ($shard2_price * $shard2.fuse_amount)
                  ) as $cost

                # Total output revenue
                | (output_price($bzPricing) * $countNum) as $moneyIN

                # Gross profit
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
        )
        | @tsv
    ' "$CACHE_PATH" "$DATA" | column -t -s $'\t'
}

calculate_investment(){
    read -rp "How much money you got (e.g. 5000000 or 5m): " RAW_INPUT

    FILTEREDNUMBER=$(echo "$RAW_INPUT" | tr '[:upper:]' '[:lower:]' | sed -E 's/k/*1000/g; s/m/*1000000/g; s/b/*1000000000/g')
    if [[ ! "$FILTEREDNUMBER" =~ ^[0-9.*]+$ ]] || [[ -z "$FILTEREDNUMBER" ]]; then
        echo "Invalid input :("
        read -rn 1 -p ""
        return
    fi

    BUDGET=$(awk "BEGIN {printf \"%.0f\", $FILTEREDNUMBER}")

    jq -s -r --argjson min_vol "${MIN_VOL:-0}" --argjson budget "${BUDGET:-0}" --argjson instantbuy "${INSTANT_BUY_VOL:-0}"  --arg short_long "$SHORT_LONG_FLAGE" --argjson min_sell_cash "$MIN_SELLCASH" '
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

        # Ingredients are always bought instantly
        def input_price($item):
            ($item.buyPrice // 0);

        def output_price($item):
            if $short_long == "short" then
                ($item.sellPrice // 0)
            else
                ($item.buyPrice // 0)
            end;

        def output_volume($item):
            if $short_long == "short" then
                ($item.buyMovingWeek // 0)
            else
                ($item.sellMovingWeek // 0)
            end;

        [
            $recipes | to_entries[] as $output_stream
            | ($shards[$output_stream.key]) as $metainfo
            | ($bz[$metainfo.internal_id].quick_status) as $bzPricing
            | select(output_price($bzPricing) > 0 and output_volume($bzPricing) >= $min_vol and ($short_long != "long" or (($bzPricing.sellVolume // 0) * ($bzPricing.buyPrice // 0)) >= $min_sell_cash))

            | $output_stream.value | to_entries[] as $yeild_count
            | ($yeild_count.key | tonumber) as $countNum
            | $yeild_count.value[] as $fusion_pair
            | select($fusion_pair[0] <= $fusion_pair[1])

            | ($shards[$fusion_pair[0]]) as $shard1
            | ($shards[$fusion_pair[1]]) as $shard2
            | input_price($bz[$shard1.internal_id].quick_status) as $shard1_price
            | input_price($bz[$shard2.internal_id].quick_status) as $shard2_price

            | select($shard1_price > 0 and $shard2_price > 0)
            | (($shard1_price * $shard1.fuse_amount) + ($shard2_price * $shard2.fuse_amount)) as $cost
            | (output_price($bzPricing) * $countNum * 0.9875) as $moneyIN
            | ($moneyIN - $cost) as $profit

            | select($profit > 0 and $cost <= $budget)

            | (output_volume($bzPricing) / 7) as $dailyVol

            | ([($bzPricing.buyVolume // 0), $dailyVol] | min) as $safeVolume

            | ($budget / $cost | floor) as $maxBudgetCrafts
            | ((($safeVolume * $instantbuy) / $countNum) | floor) as $maxVolCrafts
            | ([$maxBudgetCrafts, $maxVolCrafts] | min) as $crafts

            | select($crafts >= 1)

            | {
                name: $metainfo.name,
                yield_per_craft: $countNum,
                in1: "\($shard1.name) x\($shard1.fuse_amount * $crafts)",
                in2: "\($shard2.name) x\($shard2.fuse_amount * $crafts)",
                unit_profit: $profit,
                crafts: $crafts,
                max_budget_crafts: $maxBudgetCrafts,
                total_items: ($countNum * $crafts),
                total_cost: ($cost * $crafts),
                total_profit: ($profit * $maxBudgetCrafts),
                practical_profit: ($profit * $crafts),
                weekly_vol: output_volume($bzPricing),
                instant_vol: ($bzPricing.buyVolume // 0)
            }
        ]
        | sort_by(-.practical_profit)[0] as $best
        | if $best == null then
            "None found in this budget"
        else
            "Optimal selection is",
            "Strategy         : \($short_long)",
            "Target Output    : \($best.name)",
            "Practical Crafts : \($best.crafts | numberformat) crafts (\($best.total_items | numberformat) shards) [Budget Max: \($best.max_budget_crafts | numberformat)]",
            "Weekly Volume    : \($best.weekly_vol | numberformat) transactions/week",
            "Active Buy Orders: \($best.instant_vol | numberformat)",
            "Shard 1          : \($best.in1)",
            "Shard 2          : \($best.in2)",
            "Practical Cost   : \($best.total_cost | numberformat) coins",
            "NET PROFIT (Max) : \($best.total_profit | numberformat) coins",
            "PRACTICAL PROFIT : \($best.practical_profit | numberformat) coins"
        end
    ' "$CACHE_PATH" "$DATA"

    echo ""
    read -rn 1 -p "Press any KEY to return"
}

generate_recipes(){
    local url="https://raw.githubusercontent.com/Campionnn/SkyShards-Parser/refs/heads/master/dist/fusion-data.json"
    local tmp_file=""
    local output_file=""

    safe_cleanup(){
        if [[ -n "$tmp_file" && -f "$tmp_file" ]]; then
            rm -f -- "$tmp_file"
        fi

        if [[ -n "$output_file" && -f "$output_file" ]]; then
            rm -f -- "$output_file"
        fi
    }

    tmp_file=$(mktemp) || {
        echo "Failed to create temp file" >&2
        return 1
    }

    output_file=$(mktemp "./fusion_recipes.json.XXXXXX") || {
        echo "Failed to create temporary output file" >&2
        safe_cleanup
        return 1
    }

    echo "Downloading SkyShards data"

    if ! curl -fsSL "$url" -o "$tmp_file"; then
        echo "Failed to download" >&2
        safe_cleanup
        return 1
    fi

    if ! jq empty "$tmp_file" >/dev/null 2>&1; then
        echo "Invalid JSON" >&2
        safe_cleanup
        return 1
    fi

    if ! jq '.' "$tmp_file" > "$output_file"; then
        echo "Couldn' process"
        safe_cleanup
        return 1
    fi

    if ! mv -f -- "$output_file" fusion_recipes.json; then
        echo "Failed to replace fusion_recipes.json" >&2
        safe_cleanup
        return 1
    fi

    output_file=""

    safe_cleanup

    echo "Generated fusion_recipes.json"
}
#main code bit
fetch_data 0

while true; do
    clear
    echo "===============================*=====================*==============================="
    echo "                     Hypixel Skyblock Shard TTY client ($SHORT_LONG_FLAGE)"
    echo "===============================*=====================*==============================="

    render_table

    echo "-------------------------------------------------------------------------------------"
    echo "[1] Calculate investment [2] Short/Long Mode [3] Refresh recipes [h] Help [q] Quit"
    echo "-------------------------------------------------------------------------------------"

    read -rn 1 -p "" CHOICE
    echo ""

    case "$CHOICE" in
        1)
            fetch_data 0
            clear
            calculate_investment
            clear
           ;;
        2)
            if [[ "$SHORT_LONG_FLAGE" == "short" ]]; then
                SHORT_LONG_FLAGE="long"
            else 
                SHORT_LONG_FLAGE="short"
            fi
            clear
            ;;
        3)
            clear
            generate_recipes || exit 1
            ;;
        h|H)
            clear
            echo "jerryblockTTY Guide"
            echo "-------------------------------------------------------------------------------------"
            echo "Use the investement tool [1] to find the optimal fusion based on profit, weekly volume and current offers for a given budget."
            echo "Use [2] to change between short (instant buy and instant sell) and long (instant buy and sell offer)."
            echo ""

            read -rn 1 -p "Press any KEY to return"
            ;;
        q|Q)
            echo "Bye bye"
            sleep 1
            clear
            exit 0
            ;;
        *)
            fetch_data 0
            ;;
    esac
done
