# DataFlux

When people are first taught data saving in Roblox, they often learn through Instances and value objects. That approach can feel intuitive, but using Instances as the underlying way to manage saved data can become inefficient. As scripters gain experience, many move toward abstracted data structures and modules like ProfileStore, which are more performant but can feel less familiar and more complex.

DataFlux is my attempt to bring those ideas together. It uses abstracted data under the hood, with ProfileStore handling the profile sessions, while metatables make the data feel natural to work with—closer to how a beginner might use Instances, with some alterations and shortcuts.

This module was in active development for roughly two years and is still being polished. It is nearing completion, but this repository is not a completely clean port of the final studio project. A separate `.rbxm` file will be posted later with the complete, production-ready version.

The current goal of DataFlux is to provide a system that is:

- **Cohesive** - one framework for loading, changing, saving, syncing, and observing player data
- **Fast and reliable** - session locking and saving are handled through a battle-tested profile system
- **Easy to use** - metatables expose saved data in an Instance-like way
- **Performant** - server-side cache, abstraction, UID-based records, and selective client replication reduce unnecessary work

DataFlux is also designed to work together with **PersistentFramework**. The two frameworks cover related parts of development, with PersistentFramework handling broader framework concerns and DataFlux handling player data.

## How It Fits Together

There are three main pieces in this repository:

### `ServerScriptService/DataFlux.luau`

The main server module. It handles:

- registering data stores and data entries
- loading saved data for players
- creating server-side data proxies
- serializing values before they are saved
- saving player profiles
- forwarding updates to clients
- player cleanup and shutdown saves
- Instance-like child and attribute APIs

### `ServerScriptService/DataFlux/ProfileCatalyst.luau`

A small bridge between DataFlux and ProfileStore. It loads and saves ProfileStore sessions for each player and store.

### `ServerScriptService/DataFlux/ProfileStore.luau`

The community module **ProfileStore** by **loleris**. This is the foundation that provides profile session locking, periodic saving, reconciliation, and safer DataStore access.

### `ReplicatedStorage/FluxClient.luau`

The client-side companion module. FluxClient receives store snapshots and targeted update events, then exposes read-only data proxies to the LocalScript side.

The server remains the source of truth. FluxClient mirrors data and is intended for observing or reading that data, not for directly treating it as an authorization boundary.

## Data Model

DataFlux represents an entry as a table with Instance-like behavior. An entry can have:

- `Name`
- `Value`
- `AbsoluteValue`
- `ClassName`
- `UID`
- `Parent`
- `childrenData`
- `attributes`

You can work with entries using methods such as:

- `GetChildren`
- `GetDescendants`
- `FindFirstChild`
- `FindFirstAncestor`
- `WaitForChild`
- `GetAttribute`
- `SetAttribute`
- `AddChild`
- `RemoveChild`
- `Destroy`
- `IsA`
- `IsDescendantOf`

Supported value classes include common Roblox value types such as `NumberValue`, `IntValue`, `StringValue`, `BoolValue`, `CFrameValue`, `Vector3Value`, and `Color3Value`.

Internally, CFrame, Vector3, and Color3 values are translated into DataStore-safe tables and converted back when entries are recreated.

## Defining a Data Store

Data entries are declared with `DataFlux.new`. The returned config can be connected to an initialization callback and added to a named data group.

```lua
local DataFlux = require(game.ServerScriptService.DataFlux)

DataFlux.new("Coins", nil, Instance.new("IntValue"))
	:OnInitialize()
	:Connect(function(player, coins)
		print(player.Name, "loaded with", coins.Value, "coins")
	end)
	:EstablishDataGroup("PlayerData")
```

Child entries can belong to a named parent:

```lua
DataFlux.new("Level", nil, Instance.new("IntValue"))
	:EstablishDataGroup("PlayerData")

DataFlux.new("EquippedPet", "Pets", Instance.new("StringValue"))
	:EstablishDataGroup("PlayerData")
```

`EstablishDataGroup` accepts options on the returned configuration:

```lua
local group = DataFlux.new("Inventory", nil, Instance.new("Folder"))
	:EstablishDataGroup("PlayerData")

group:Abstractify()
```

Available options include:

- `Abstractify()` - avoid creating normal Roblox Instance children for an abstracted store
- `DisableAutoSave()` - keep this store out of automatic player-removal saves
- `Silent()` - disable normal update events and client replication for the store

## Starting the Framework

Initialize DataFlux after all data groups have been declared:

```lua
local DataFlux = require(script.Parent.DataFlux)

-- Register stores above this line
DataFlux.Init(function(player)
	print("Loading data for", player.Name)
end)
```

`Init`:

- loads data for existing players
- connects `PlayerAdded`
- runs the optional pre-load callback
- saves when players leave
- handles shutdown saves
- starts the server-side FluxClient remotes

## Server-Side Usage

Wait for a player to finish loading:

```lua
if DataFlux:WaitForLoad(player) then
	local coins = DataFlux:GetStore("PlayerData")
		:OfPlayer(player)
		:WithAncestor("Coins")

	print(coins.Value)
end
```

The yield-aware versions are useful while setup is still settling:

```lua
local coins = DataFlux:GetStore("PlayerData")
	:OfPlayerAndYield(player)
	:WithAncestor("Coins")
```

Save one store or all stores:

```lua
DataFlux:SavePlayer(player, "PlayerData", false)
```

The arguments are:

- `player` - a specific player, or `nil` for every player
- `dataStoreName` - a store name, or `nil` for all stores
- `endSession` - end that profile session after saving
- `translateOnly` - update profile data without immediately calling ProfileStore save

You can also observe saves:

```lua
DataFlux.OnSave:Connect(function(player, dataStoreName, endSession, translateOnly)
	print("Saving", player.Name, dataStoreName)
end)
```

## Events

Data entries expose Roblox-style signals:

```lua
coins.Changed:Connect(function(newValue)
	print("Coins changed:", newValue)
end)

inventory.ChildAdded:Connect(function(child)
	print("Added:", child.Name)
end)

inventory.ChildRemoved:Connect(function(child)
	print("Removed:", child.Name)
end)

inventory.DescendantAdded:Connect(function(descendant)
	print("Descendant added:", descendant.Name)
end)

coins.AttributeChanged:Connect(function(attributeName)
	print("Attribute changed:", attributeName)
end)

coins:GetAttributeChangedSignal("Rarity"):Connect(function(newValue)
	print("Rarity:", newValue)
end)
```

Other entry signals include `DescendantRemoved` and `Destroying`.

## Attributes and Children

```lua
coins:SetAttribute("Source", "Quest")
print(coins:GetAttribute("Source"))

local sword = inventory:AddChild("Sword", "Iron Sword", "StringValue")
sword:SetAttribute("Power", 25)
```

Removing and destroying entries is just as Instance-like:

```lua
inventory:RemoveChild(sword.UID)
sword:Destroy()
```

## Client-Side Usage

Require FluxClient from ReplicatedStorage and initialize it from a LocalScript:

```lua
local FluxClient = require(game.ReplicatedStorage.FluxClient)

FluxClient.Init()

FluxClient:LoadStore(
	game.Players.LocalPlayer,
	"PlayerData",
	"Whitelist",
	{ "Changed", "ChildAdded", "ChildRemoved" }
)
```

The client can then wait for and access data:

```lua
local coins = FluxClient:WaitAncestorDataOnStore(
	game.Players.LocalPlayer.UserId,
	"PlayerData",
	"Coins"
)

print(coins.Value)
```

There are a few other lookup helpers:

```lua
FluxClient:FindAncestorDataOnStore(userId, "PlayerData", "Inventory")
FluxClient:FindChildOfAncestor(userId, "PlayerData", "Inventory", "Sword")
FluxClient:WaitChildOfAncestor(userId, "PlayerData", "Inventory", "Sword")
```

Or use the chained store API:

```lua
local inventory = FluxClient:GetStore("PlayerData")
	:OfPlayerAndYield(game.Players.LocalPlayer)
	:WithAncestor("Inventory")
```

Client data entries are read-only proxies. Use normal server validation and RemoteFunctions/RemoteEvents for gameplay or purchase changes instead of trusting the mirrored value.

## Replication and Filtering

Client stores can use:

- `"Whitelist"` - receive only selected event types
- `"Blacklist"` - receive every event except selected event types

`LoadStore` also accepts a list of attributes to control attribute replication. This lets clients receive only the data or event classes that a feature actually needs.

## Reliability and Saving

ProfileStore provides session locking so another server cannot safely operate on the same profile at the same time. DataFlux serializes its in-memory entries into ProfileStore data on save.

When a player leaves, DataFlux saves each enabled store and ends the profile session. On shutdown, the framework follows the same cleanup path.

The default ProfileCatalyst autosave interval is 300 seconds. It can be changed from the catalyst, although shorter intervals should be used carefully:

```lua
profileCatalyst:SetAutosaveInterval(300)
```

DataStore writes still cost budget and still have normal Roblox failure cases, so saving aggressively is not free. The framework is currently tuned around periodic saves plus player-leave and shutdown saves.

## Repository Status

This repository is a readable source port rather than a polished drop-in package. A few things may look unfinished or differ from the final `.rbxm`:

- not every final module or setup instance is included
- this port can contain temporary or disabled code
- some APIs may change while the framework is polished
- comments and documentation reflect the design as it is evolving
- the included ProfileStore is the community module with its original documentation and credit

The intended setup is separate from the public port: place the server framework under `ServerScriptService`, keep the FluxClient module in `ReplicatedStorage`, and provide matching `Load` and `Transmission` RemoteEvents used by the scripts.

## Credits

- **PersistentMoon / Shizuka / aashizuka** - DataFlux and PersistentFramework design and implementation
- **loleris** - ProfileStore
