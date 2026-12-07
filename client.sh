#!/usr/bin/env bash
set -o pipefail
DATA="fusion_recipes.json"
MIN_VOL=1000
MIN_SELLCASH=50000000
CACHE_TIMING=120
CACHE_PATH="./bazzar.json"
INSTANT_BUY_VOL=0.05 #instant SELL/BUY priaces are based on weighted 2%
SHORT_LONG_FLAGE="short"
BAZAAR_FETCH_TIME=0

DATA_MODE="file"
BAZAAR_DATA=""
RECIPE_DATA=""

curl(){
    command curl --connect-timeout 1 --max-time 1 "$@"
}

check_storage(){
    local test_file

    if [[ -e "$CACHE_PATH" && ! -r "$CACHE_PATH" ]]; then
        echo "Cannot read Bazaar cache. Using memory mode." >&2
        DATA_MODE="memory"
        return 1
    fi

    if [[ -e "$DATA" && ! -r "$DATA" ]]; then
        echo "Cannot read recipe file. Using memory mode." >&2
        DATA_MODE="memory"
        return 1
    fi

    if [[ -s "$CACHE_PATH" ]] && ! jq -e '
        .products | type == "object"
    ' "$CACHE_PATH" >/dev/null 2>&1; then
        echo "Invalid Bazaar cache. Using memory mode." >&2
        DATA_MODE="memory"
        return 1
    fi

    if [[ -s "$DATA" ]] && ! jq -e '
        (.shards | type == "object") and
        (.recipes | type == "object")
    ' "$DATA" >/dev/null 2>&1; then
        echo "Invalid recipe file. Using memory mode." >&2
        DATA_MODE="memory"
        return 1
    fi

    test_file=$(mktemp "$(dirname "$CACHE_PATH")/.bazzar_test.XXXXXX" 2>/dev/null) || {
         echo "Cannot create Bazaar temporary files. Using memory mode." >&2
         DATA_MODE="memory"
         return 1
     }

    rm -f -- "$test_file"

    test_file=$(mktemp "./${DATA}.XXXXXX" 2>/dev/null) || {
        echo "Cannot create recipe temporary files. Using memory mode." >&2
        DATA_MODE="memory"
        return 1
    }

    rm -f -- "$test_file"

    DATA_MODE="file"
    return 0
}

load_memory_data(){
    if [[ -r "$CACHE_PATH" ]]; then
        if jq -e '.products | type == "object"' "$CACHE_PATH" >/dev/null 2>&1; then
            BAZAAR_DATA=$(jq -c '.' "$CACHE_PATH")

            if stat -c %Y "$CACHE_PATH" >/dev/null 2>&1; then
                BAZAAR_FETCH_TIME=$(stat -c %Y "$CACHE_PATH")
            else
                BAZAAR_FETCH_TIME=$(stat -f %m "$CACHE_PATH")
            fi
        fi
    fi

    if [[ -r "$DATA" ]]; then
        if jq -e '
            (.shards | type == "object") and
            (.recipes | type == "object")
        ' "$DATA" >/dev/null 2>&1; then
            RECIPE_DATA=$(jq -c '.' "$DATA")
        fi
    fi
}

jq_data(){
    if [[ "$DATA_MODE" == "file" ]]; then
        jq "$@" "$CACHE_PATH" "$DATA"
    else
        jq "$@" \
            <(printf '%s\n' "$BAZAAR_DATA") \
            <(printf '%s\n' "$RECIPE_DATA")
    fi
}

fetch_data(){
    local need_refresh=0
    local force_refresh=$1
    local response
    local new_data
    local now
    local file_mtime

    if [[ "$DATA_MODE" == "memory" ]]; then
        now=$(date +%s)

        if [[ "$force_refresh" == "1" ]] ||
           [[ -z "$BAZAAR_DATA" ]] ||
           (( now - BAZAAR_FETCH_TIME >= CACHE_TIMING )); then
            need_refresh=1
        fi

    elif [[ "$force_refresh" == "1" ]] || [[ ! -s "$CACHE_PATH" ]]; then
        need_refresh=1
    else
        if stat -c %Y "$CACHE_PATH" >/dev/null 2>&1; then
            file_mtime=$(stat -c %Y "$CACHE_PATH") #fix for mac vs linux
        else
            file_mtime=$(stat -f %m "$CACHE_PATH")
        fi

        now=$(date +%s)

        if (( now - file_mtime >= CACHE_TIMING )); then
            need_refresh=1
        fi
    fi

    if (( need_refresh == 1 )); then #fetch data
        echo "Refreshing data" >&2

        if [[ "$DATA_MODE" == "file" ]]; then
            if curl -fsSL "https://api.hypixel.net/v2/skyblock/bazaar" |
                jq -ce '
                    if (.products | type) == "object" then
                        {
                            products: (
                                .products |
                                with_entries(select(.key | contains("SHARD")))
                            )
                        }
                    else
                        error("Invalid Bazaar data")
                    end
                ' > "${CACHE_PATH}.tmp" &&
                [[ -s "${CACHE_PATH}.tmp" ]]; then

                if mv "${CACHE_PATH}.tmp" "$CACHE_PATH"; then
                    return 0
                fi

                echo "Cannot replace cache. Switching to memory mode." >&2
                rm -f -- "${CACHE_PATH}.tmp"

                if [[ -r "$CACHE_PATH" ]] &&
                   jq -e '.products | type == "object"' "$CACHE_PATH" >/dev/null 2>&1; then
                    BAZAAR_DATA=$(jq -c '.' "$CACHE_PATH")

                    if stat -c %Y "$CACHE_PATH" >/dev/null 2>&1; then
                        BAZAAR_FETCH_TIME=$(stat -c %Y "$CACHE_PATH")
                    else
                        BAZAAR_FETCH_TIME=$(stat -f %m "$CACHE_PATH")
                    fi
                fi

                DATA_MODE="memory"
            else
                rm -f -- "${CACHE_PATH}.tmp"
                echo "Fetching data failed, using old data" >&2

                if [[ -s "$CACHE_PATH" ]] &&
                   jq -e '.products | type == "object"' "$CACHE_PATH" >/dev/null 2>&1; then
                    return 0
                fi

                return 1
            fi
        fi
    fi

    if [[ "$DATA_MODE" == "memory" && "$need_refresh" == "1" ]]; then
        if ! response=$(curl -fsSL "https://api.hypixel.net/v2/skyblock/bazaar"); then
            echo "Fetching data failed, using old data" >&2
            [[ -n "$BAZAAR_DATA" ]] && return 0
            return 1
        fi

        if ! new_data=$(jq -ce '
            if (.products | type) == "object" then
                {
                    products: (
                        .products |
                        with_entries(select(.key | contains("SHARD")))
                    )
                }
            else
                error("Invalid Bazaar data")
            end
        ' <<< "$response"); then
            echo "Invalid Bazaar data. Using old data." >&2
            [[ -n "$BAZAAR_DATA" ]] && return 0
            return 1
        fi

        BAZAAR_DATA="$new_data"
        BAZAAR_FETCH_TIME=$(date +%s)
    fi

    return 0
}


render_table(){
    jq_data -s -r --argjson min_vol "$MIN_VOL" --arg short_long "$SHORT_LONG_FLAGE" '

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
                | select($metainfo != null and $metainfo.internal_id != null)
                | ($bz[$metainfo.internal_id].quick_status) as $bzPricing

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

                | input_price($bz[$shard1.internal_id].quick_status) as $shard1_price
                | input_price($bz[$shard2.internal_id].quick_status) as $shard2_price

                | select($shard1_price > 0 and $shard2_price > 0)

                | (
                    ($shard1_price * $shard1.fuse_amount)
                    + ($shard2_price * $shard2.fuse_amount)
                  ) as $cost

                | (output_price($bzPricing) * $countNum) as $moneyIN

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
    ' | column -t -s $'\t'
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

    jq_data -s -r --argjson min_vol "${MIN_VOL:-0}" --argjson budget "${BUDGET:-0}" --argjson instantbuy "${INSTANT_BUY_VOL:-0}"  --arg short_long "$SHORT_LONG_FLAGE" --argjson min_sell_cash "$MIN_SELLCASH" '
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

        [
            $recipes | to_entries[] as $output_stream
            | ($shards[$output_stream.key]) as $metainfo
            | select($metainfo != null and $metainfo.internal_id != null)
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
    '

    echo ""
    read -rn 1 -p "Press any KEY to return"
}

generate_recipes(){
    local url="https://raw.githubusercontent.com/Campionnn/SkyShards-Parser/refs/heads/master/dist/fusion-data.json"
    local tmp_file=""
    local output_file=""
    local response=""
    local new_data=""

    if [[ "$DATA_MODE" == "memory" ]]; then
        echo "Downloading SkyShards data"

        if ! curl -fsSL "$url"; then
            echo "Failed to download" >&2
            [[ -n "$RECIPE_DATA" ]] && return 0
            return 1
        fi

        if ! new_data=$(jq -ce '
            if (
                (.shards | type == "object") and
                (.recipes | type == "object")
            ) then . else error("Invalid JSON") end
        ' <<< "$response"); then
            echo "Invalid recipe data" >&2
            [[ -n "$RECIPE_DATA" ]] && return 0
            return 1
        fi

        RECIPE_DATA="$new_data"

        echo "Generated recipes in memory"
        return 0
    fi

    safe_cleanup(){
        if [[ -n "$tmp_file" && -f "$tmp_file" ]]; then
            rm -f -- "$tmp_file"
        fi

        if [[ -n "$output_file" && -f "$output_file" ]]; then
            rm -f -- "$output_file"
        fi
    }

    tmp_file=$(mktemp) || {
        echo "Cannot create temporary file. Switching to memory mode." >&2
        DATA_MODE="memory"
        generate_recipes
        return $?
    }

    output_file=$(mktemp "./${DATA}.XXXXXX") || {
        echo "Cannot create output file. Switching to memory mode." >&2
        safe_cleanup
        DATA_MODE="memory"
        generate_recipes
        return $?
    }

    echo "Downloading SkyShards data"

    if ! curl -fsSL "$url" -o "$tmp_file"; then
        echo "Failed to download" >&2
        safe_cleanup
        return 1
    fi

    if ! jq -e '
        (.shards | type == "object") and
        (.recipes | type == "object")
    ' "$tmp_file" >/dev/null 2>&1; then
        echo "Invalid recipe data" >&2
        safe_cleanup
        return 1
    fi

    if ! jq -c '.' "$tmp_file" > "$output_file"; then
        echo "Could not process recipe data" >&2
        safe_cleanup
        return 1
    fi

    if ! mv -f -- "$output_file" "$DATA"; then
        echo "Failed to replace fusion_recipes.json. Switching to memory mode." >&2

        RECIPE_DATA=$(jq -c '.' "$tmp_file")
        safe_cleanup

        if [[ -n "$RECIPE_DATA" ]]; then
            DATA_MODE="memory"
            return 0
        fi

        return 1
    fi

    RECIPE_DATA=$(jq -c '.' "$tmp_file")

    output_file=""

    safe_cleanup

    echo "Generated fusion_recipes.json"
    return 0
}
#main code bit
check_storage || DATA_MODE="memory"
load_memory_data
fetch_data 0 || {
    echo "Could not load Bazaar data."
    exit 1
}
if [[ "$DATA_MODE" == "memory" && -z "$RECIPE_DATA" ]]; then
    generate_recipes || exit 1
elif [[ "$DATA_MODE" == "file" && ! -s "$DATA" ]]; then
    generate_recipes || exit 1
fi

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
            generate_recipes
            read -rn 1 -p "Press any KEY to return"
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
