# Guide
jerryblockTTY is a TTY client for the game, Skyblock, on the Hypixel Minecraft Server, specifically bazzar shard fusions, similar to other calculators such as [SkyShards](https://skyshards.com/) or [Shard Fusions](https://shardfusions.com/).

fusion_recipes.json contains a list of fusion recipes generated from the [SkyShards Parser](https://github.com/Campionnn/SkyShards-Parser). 

Run client.sh which will generate a table of optimal fusions for profit. Use the investement tool by pressing 1 to find the optimal fusion based on profit, weekly volume and current offers for a given budget. Change between short (instant buy and instant sell) and long (instant buy and sell offer).

Data is cached to /tmp/bazzar.json, refreshing every 120 seconds automatically. Default threshold requirements is 1000+ volume and profit is capped to 5% of instant buy volume.

# How to run
Run client.sh

