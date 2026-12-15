-- Discord: wasuretayo. | Roblox: PersistentMoon
-- Note: This is the client sided handler for my Datastore module 'DataFlux' it handles replication and ease-of-use on the client side.

type className = "NumberValue" | "StringValue" | "BoolValue" | "CFrameValue" | "Vector3Value"
| "Color3Value" | "Folder" | "ObjectValue" | "ValueBase" | "Player"

export type Changed = {
	Connect: (self: Changed, func: (NewValue: any) -> ()) -> Connection,
}

export type ChildAdded = { --
	Connect: (self: ChildAdded, func: (Child: ReadOnlyEntry) -> ()) -> Connection,
}

export type ChildRemoved = { --
	Connect: (self: ChildRemoved, func: (Child: ReadOnlyEntry) -> ()) -> Connection,
}

export type DescendantAdded = {
	Connect: (self: DescendantAdded, func: (Descendant: ReadOnlyEntry) -> ()) -> Connection,
}

export type DescendantRemoved = {
	Connect: (self: DescendantRemoved, func: (Descendant: ReadOnlyEntry) -> ()) -> Connection,
}

export type Destroying = { --
	Connect: (self: Destroying, func: () -> ()) -> Connection,
}

export type BaseEntry = { --For easier identification on client sided script, these are the expected properties of a 'DataEntry' class in the client side
	Name: string, -- name of the data
	Value: any, -- the value it contains (This does not actually exist inside the proxy)
	AbsoluteValue: any, -- this is the property that actually holds the value, the proxy reads Value from it through __index and Changed events from the server update it
	ClassName: string, -- 'ClassName' of the data, e.g NumberValue, Folder, etc.
	UID: string, -- each entry has it's own unique id
	AssignedStore: string, --
	Parent: ReadOnlyEntry, -- some entries are nested or belong to other entries, this allows for quick lookup on whereever this entry is nested into
	InstanceConnection: Instance?, -- if the data is not abstracted, it will be linked to an actual instance inside the player
	childrenData: {[string]: string}, -- {uid = name} of the direct children
	attributes: {[string]: any}, -- attributes, just like how normal instances have attributes
}

export type ReadOnlyEntry = BaseEntry & { --these are all your rudimentary methods and signals that any normal instance has, the goal is to mimick them
	GetChildren: (self: ReadOnlyEntry) -> {[string]: string}, --
	GetDescendants: (self: ReadOnlyEntry) -> {[string]: ReadOnlyEntry}, --
	FindFirstChild: (self: ReadOnlyEntry, ChildName: string, Recursive: boolean?) -> ReadOnlyEntry?, --
	FindFirstChildOfClass: (self: ReadOnlyEntry, ClassName: className, Recursive: boolean?) -> ReadOnlyEntry?, --
	FindFirstChildWhichIsA: (self: ReadOnlyEntry, ClassName: className, Recursive: boolean?) -> ReadOnlyEntry?, --
	FindFirstAncestor: (self: ReadOnlyEntry, AncestorName: string) -> ReadOnlyEntry?, --
	FindFirstAncestorOfClass: (self: ReadOnlyEntry, ClassName: className) -> ReadOnlyEntry?, --
	FindFirstAncestorWhichIsA: (self: ReadOnlyEntry, ClassName: className) -> ReadOnlyEntry?, --
	FindFirstDescendant: (self: ReadOnlyEntry, DescendantName: string) -> ReadOnlyEntry?, --
	WaitForChild: (self: ReadOnlyEntry, ChildName: string, TimeOut: number?) -> ReadOnlyEntry?, --
	GetAttribute: (self: ReadOnlyEntry, AttributeName: string) -> any, --
	GetAttributes: (self: ReadOnlyEntry) -> {[string]: any}, --
	GetAttributeChangedSignal: (self: ReadOnlyEntry, AttributeName: string) -> {
		Connect: (self: Changed, func: (NewValue: any) -> ()) -> Connection,
	},
	IsA: (self: ReadOnlyEntry, ClassName: className) -> boolean, --
	IsDescendantOf: (self: ReadOnlyEntry, Ancestor: ReadOnlyEntry) -> boolean,

	Changed: Changed,
	ChildAdded: ChildAdded,
	ChildRemoved: ChildRemoved,
	DescendantAdded: DescendantAdded,
	DescendantRemoved: DescendantRemoved,
	Destroying: Destroying,
	[string]: ReadOnlyEntry,
}

export type Connection = {
	Connected: boolean,
	Disconnect: (self: Connection) -> (),
}

export type BaseEvents = "Changed" | "ChildAdded" | "ChildRemoved" | "GetAttributeChangedSignal" | "DescendantAdded" | "DescendantRemoved" | "Destroying"

type Callback = (...any) -> ()

type Signal = {
	Connect: (self: Signal, func: Callback) -> Connection,
	Once: (self: Signal, func: Callback) -> Connection,
	Wait: (self: Signal, timeOut: number?) -> any,
}

type RetrievalType = "Whitelist" | "Blacklist"
type StoreLevels = {[number]: {[string]: any}}

type AncestorQuery = {
	WithAncestor: (self: AncestorQuery, ancestorName: string) -> ReadOnlyEntry?,
}

type StoreQuery = {
	OfPlayer: (self: StoreQuery, player: Player | number | string) -> AncestorQuery?,
	OfPlayerAndYield: (self: StoreQuery, player: Player | number | string) -> AncestorQuery?,
}

local players = game:GetService("Players")
local runService = game:GetService("RunService")
local client = players.LocalPlayer

-- raw replicated data stays separate from the proxies so the server's copy is the only source of truth and proxies stay tiny
local loadedStores = {} -- loadedStores[userId][storeName][level][uid]
-- the same uid always returns the same proxy table, otherwise two lookups of one entry would never compare equal
local proxyData = {} -- proxyData[userId][uid]
local storeFunctions = {} -- storeFunctions[userId][uid][eventName][uKey] = callback
local trackedTables = {loadedStores, proxyData, storeFunctions} -- everything keyed by userId, so one sweep can clean all three

-- forward declared because CreateProxy needs metaProxy, which needs the read functions, which need CreateProxy
local CreateProxy: (uid: string, level: number, parentId: string?, childrenData: {[string]: string}?) -> ReadOnlyEntry?

local FluxClient = {
	RemoteTransmission = script.Transmission,
	RemoteLoad = script.Load,
	connectionStates = {
		changed = "Changed",
		childAdded = "ChildAdded",
		childRemoved = "ChildRemoved",
		descendantAdded = "DescendantAdded",
		descendantRemoved = "DescendantRemoved",
		attributeChanged = "AttributeChanged",
		destroying = "Destroying",
	},
}

local states = FluxClient.connectionStates

-- these events have no live entry to wrap (a value change, or an entry that is already gone) so listeners get the raw arguments
local rawArgEvents = {
	[states.changed] = true,
	[states.destroying] = true,
	[states.childRemoved] = true,
	[states.descendantRemoved] = true,
}

local translationTable = {
	["Changed"] = states.changed,
	["ChildAdded"] = states.childAdded,
	["Destroying"] = states.destroying,
	["ChildRemoved"] = states.childRemoved,
	["DescendantAdded"] = states.descendantAdded,
	["DescendantRemoved"] = states.descendantRemoved,
	["AttributeChanged"] = states.attributeChanged,
}

-- only these keys are read straight from the replicated entry, anything else is treated as a child name (similar to instances)
local entryLookup = {
	Name = true,
	Value = true,
	AbsoluteValue = true,
	ClassName = true,
	UID = true,
	AssignedStore = true,
	Parent = true,
	InstanceConnection = true,
	childrenData = true,
	attributes = true,
}

function FluxClient:GetDataKeyFromUID(uid: string): string? -- get the data store name just by a UID of an entry
	-- Pattern: "UID_<userId>_<dataKey>_<timestamp>_<counter>"
	local dataKey = uid:match("^UID_%d+_([%w]+)_%d+_%d") -- For player UIDs
		or uid:match("^UID_SERVERID_([%w]+)_%d+_%d") -- For server UIDs

	return dataKey -- Returns nil if no dataKey exists
end

function FluxClient:GetPlayerFromUID(uid: string): Player? -- get the player just by a UID of an entry
	-- Extract userId from UID (format: "UID_<userId>_<timestamp>_<counter>")
	local userId = self:GetUserIdFromUID(uid)

	return userId and players:GetPlayerByUserId(userId)
end

function FluxClient:GetUserIdFromUID(uid: string?): number? --cheaper than GetPlayerFromUID since it only parses the uid, and it still works after the player has left
	if not uid then return nil end

	local userIdStr = uid:match("^UID_(%d+)_") -- Matches "UID_123456_..."

	return userIdStr and tonumber(userIdStr)
end

-- almost every entry function needs both keys, so the uid parsing lives in one place
local function GetKeys(uid: string): (number?, string?)
	return FluxClient:GetUserIdFromUID(uid), FluxClient:GetDataKeyFromUID(uid)
end

-- proxyData[userId] doesn't exist until the first proxy is made, so a plain index would error
local function GetProxy(userId: number, uid: string): ReadOnlyEntry?
	return proxyData[userId] and proxyData[userId][uid]
end

-- children only know their parent's id, so the parent's data is found one level up in loadedStores
local function GetParentProxy(userId: number, dataKey: string, entry: any): ReadOnlyEntry?
	local parentId = entry.parentId
	local storeLevels = loadedStores[userId] and loadedStores[userId][dataKey]
	local parentData = parentId and storeLevels and storeLevels[entry.level - 1] and storeLevels[entry.level - 1][parentId]

	if not parentData then return nil end

	return GetProxy(userId, parentId) or CreateProxy(parentId, entry.level - 1, parentData.parentId, parentData.childrenData)
end

-- isMatch lets one upward walk serve FindFirstAncestor, FindFirstAncestorOfClass and IsDescendantOf
local function FindAncestor(dataEntry: ReadOnlyEntry, isMatch: (ancestor: ReadOnlyEntry) -> boolean): ReadOnlyEntry?
	local userId, dataKey = GetKeys(dataEntry.UID)
	local ancestor = GetParentProxy(userId, dataKey, dataEntry)

	while ancestor do
		if isMatch(ancestor) then
			return ancestor
		end

		ancestor = GetParentProxy(userId, dataKey, ancestor)
	end

	return nil
end

-- checks the raw child data first so a proxy is only made for the child that actually matches
local function FindChild(dataEntry: ReadOnlyEntry, isMatch: (child: {Name: string, ClassName: string}) -> boolean, recursive: boolean?): ReadOnlyEntry?
	local userId, dataKey = GetKeys(dataEntry.UID)
	local childLevel = dataEntry.level + 1

	for uid in pairs(dataEntry.childrenData) do
		local childData = loadedStores[userId][dataKey][childLevel][uid]

		if childData and isMatch(childData) then
			return GetProxy(userId, uid) or CreateProxy(uid, childLevel, dataEntry.UID, childData.childrenData)
		end
	end

	if recursive then
		for _, descendant in pairs(dataEntry:GetDescendants()) do
			if isMatch(descendant) then
				return descendant
			end
		end
	end

	return nil
end

-- the store arrives from the server some time after the request, so callers poll until it exists
local function WaitForStore(userId: number, storeName: string): StoreLevels
	while not (loadedStores[userId] and loadedStores[userId][storeName]) do
		task.wait(0.02)
	end

	return loadedStores[userId][storeName]
end

-- every public lookup accepts a Player, a userId or a name, so they are all turned into a userId here once
local function ResolveUserId(player: Player | number | string): number?
	if typeof(player) == "Instance" then
		return player.UserId
	elseif typeof(player) == "string" then
		local found = players:FindFirstChild(player)

		return found and found.UserId
	end

	return player
end

-- top level entries (level 1) are the ones the store is organised around, so they are looked up by name
local function FindTopLevelEntry(userId: number, storeName: string, entryName: string): ReadOnlyEntry?
	local storeData = loadedStores[userId] and loadedStores[userId][storeName]
	local topLevel = storeData and storeData[1] -- level 1 can be missing while the store is still arriving, so it is checked before looping

	if topLevel then
		for uid, entry in pairs(topLevel) do
			if entry.Name == entryName then
				-- the cached proxy is preferred so repeated lookups return the same table instead of making a new one every call
				return GetProxy(userId, uid) or CreateProxy(uid, 1, nil, entry.childrenData)
			end
		end
	end

	return nil
end

local function FireClientEvent(uid: string, eventName: string, ...: any)
	local userId = FluxClient:GetUserIdFromUID(uid)
	local connections = storeFunctions[userId] and storeFunctions[userId][uid] and storeFunctions[userId][uid][eventName]

	-- most events fire with nothing connected to them, so the missing table is the normal case and not an error
	if connections then
		for _, callback in pairs(connections) do
			callback(...)
		end
	end
end

local function Connect(dataEntry: ReadOnlyEntry, func: Callback, category: string): Connection
	local userId = FluxClient:GetUserIdFromUID(dataEntry.UID)
	local entryUID = dataEntry.UID

	storeFunctions[userId] = storeFunctions[userId] or {}
	storeFunctions[userId][entryUID] = storeFunctions[userId][entryUID] or {}
	storeFunctions[userId][entryUID][category] = storeFunctions[userId][entryUID][category] or {}

	-- captured so Disconnect still works after the cleanup loop removed this player's tables
	local callbacks = storeFunctions[userId][entryUID][category]
	local uKey = tick() -- the key lets :Disconnect nil out exactly this callback without touching the others

	callbacks[uKey] = func

	local connection: Connection = {
		Connected = true,
		Disconnect = function(self: Connection)
			if self.Connected then
				self.Connected = false
				callbacks[uKey] = nil
			end
		end,
	}

	return connection
end

-- one signal builder for every event, so Once and Wait are written once instead of once per event type
local function MakeSignal(dataEntry: ReadOnlyEntry, category: string, firesOnce: boolean?): Signal
	local signal = {}

	function signal:Connect(func: Callback): Connection
		return Connect(dataEntry, func, category)
	end

	function signal:Once(func: Callback): Connection
		local connection: Connection

		connection = Connect(dataEntry, function(...)
			connection:Disconnect() -- disconnect first so an error inside func can't leave the connection alive
			func(...)
		end, category)

		return connection
	end

	function signal:Wait(timeOut: number?): any
		local fired, result = false, nil
		local startTime = os.clock()

		local connection = signal:Once(function(...)
			fired = true
			result = if select("#", ...) > 0 then (...) else true -- events with no args (Destroying) still return something truthy
		end)

		repeat
			task.wait()
		until fired or (timeOut ~= nil and os.clock() - startTime >= timeOut)

		connection:Disconnect() -- a timed out Wait must not leave its callback behind

		return result
	end

	if firesOnce then
		signal.Connect = signal.Once -- Destroying only ever fires once, so every connection cleans itself up
	end

	return signal
end

-- proxies hold no data themselves, these are what the __index hands back when you call a method on an entry
local DataEntryReadFunctions = {
	GetAttribute = function(dataEntry: ReadOnlyEntry, attributeName: string): any
		return dataEntry.attributes[attributeName]
	end,

	GetAttributes = function(dataEntry: ReadOnlyEntry): {[string]: any}
		return dataEntry.attributes
	end,

	GetAttributeChangedSignal = function(dataEntry: ReadOnlyEntry, attributeName: string): Signal
		-- Init splits the event on the underscore to find the attribute, so we register under that same string
		return MakeSignal(dataEntry, states.attributeChanged .. "_" .. attributeName)
	end,

	GetChildren = function(dataEntry: ReadOnlyEntry): {[string]: string}
		return dataEntry.childrenData
	end,

	GetDescendants = function(dataEntry: ReadOnlyEntry): {[string]: ReadOnlyEntry}
		local descendants = {}
		local userId, dataKey = GetKeys(dataEntry.UID)

		-- each level's children live one level deeper in loadedStores, so the walk carries the level along
		local function collect(childrenData: {[string]: string}, level: number, parentId: string)
			local childLevel = loadedStores[userId][dataKey][level + 1]

			for uid in pairs(childrenData) do
				local childData = childLevel and childLevel[uid]
				local child = GetProxy(userId, uid) or (childData and CreateProxy(uid, level + 1, parentId, childData.childrenData))

				if child then
					descendants[uid] = child
					collect(child.childrenData, child.level, child.UID)
				end
			end
		end

		collect(dataEntry.childrenData, dataEntry.level, dataEntry.UID) -- {id = name}

		return descendants
	end,

	FindFirstChild = function(dataEntry: ReadOnlyEntry, childName: string, recursive: boolean?): ReadOnlyEntry?
		return FindChild(dataEntry, function(child) return child.Name == childName end, recursive)
	end,

	FindFirstChildOfClass = function(dataEntry: ReadOnlyEntry, className: string, recursive: boolean?): ReadOnlyEntry?
		return FindChild(dataEntry, function(child) return child.ClassName == className end, recursive)
	end,

	-- entries only have an exact ClassName, so WhichIsA is the same lookup as OfClass
	FindFirstChildWhichIsA = function(dataEntry: ReadOnlyEntry, className: string, recursive: boolean?): ReadOnlyEntry?
		return dataEntry:FindFirstChildOfClass(className, recursive)
	end,

	FindFirstDescendant = function(dataEntry: ReadOnlyEntry, descendantName: string): ReadOnlyEntry?
		return dataEntry:FindFirstChild(descendantName, true)
	end,

	FindFirstAncestor = function(dataEntry: ReadOnlyEntry, ancestorName: string): ReadOnlyEntry?
		return FindAncestor(dataEntry, function(ancestor) return ancestor.Name == ancestorName end)
	end,

	FindFirstAncestorOfClass = function(dataEntry: ReadOnlyEntry, className: string): ReadOnlyEntry?
		return FindAncestor(dataEntry, function(ancestor) return ancestor.ClassName == className end)
	end,

	FindFirstAncestorWhichIsA = function(dataEntry: ReadOnlyEntry, className: string): ReadOnlyEntry?
		return dataEntry:FindFirstAncestorOfClass(className)
	end,

	IsDescendantOf = function(dataEntry: ReadOnlyEntry, ancestor: ReadOnlyEntry): boolean
		return FindAncestor(dataEntry, function(candidate) return candidate.UID == ancestor.UID end) ~= nil
	end,

	IsA = function(dataEntry: ReadOnlyEntry, className: string): boolean
		return dataEntry.ClassName == className
	end,

	WaitForChild = function(dataEntry: ReadOnlyEntry, childName: string, timeout: number?): ReadOnlyEntry?
		local startTime = os.clock()
		local lastWarningTime = startTime
		local isInfiniteWait = timeout == nil

		while true do
			local child = dataEntry:FindFirstChild(childName)

			if child then
				return child
			end

			if not isInfiniteWait and (os.clock() - startTime >= timeout) then
				return nil
			end

			-- mirrors Roblox's own infinite yield warning so a misspelled child name is easy to notice
			if isInfiniteWait and (os.clock() - lastWarningTime >= 5) then
				warn(string.format(
					"Infinite yield possible on DataEntry:WaitForChild('%s')\n%s",
					childName,
					debug.traceback()
					))

				lastWarningTime = os.clock()
			end

			task.wait(0.1) -- children arrive over the network, so polling faster than this would only burn frames
		end
	end,

	GetFullPath = function(dataEntry: ReadOnlyEntry): string
		local userId, dataKey = GetKeys(dataEntry.UID)
		local pathParts = {dataEntry.Name}
		local parent = GetParentProxy(userId, dataKey, dataEntry)

		while parent do
			table.insert(pathParts, 1, parent.Name) -- inserted at the front because we are walking from the child up to the root
			parent = GetParentProxy(userId, dataKey, parent)
		end

		return table.concat(pathParts, "/")
	end,
}

local metaProxy = { --the proxy serves as the array that mimicks instance behavior but does not contain the actual data
	__index = function(dataEntry: ReadOnlyEntry, index: string): any
		-- parentId is nil on top level entries so the lookup lands here, returning nil stops it searching the replicated data
		if index == "UID" or index == "parentId" or index == "level" then
			return rawget(dataEntry, index)
		end

		-- methods and events don't need the replicated entry, so they are checked before the data lookup
		if DataEntryReadFunctions[index] then
			return DataEntryReadFunctions[index]
		elseif translationTable[index] then
			return MakeSignal(dataEntry, translationTable[index], index == "Destroying")
		end

		local userId, dataKey = GetKeys(dataEntry.UID)
		local referral = loadedStores[userId] and loadedStores[userId][dataKey] and loadedStores[userId][dataKey][dataEntry.level][dataEntry.UID]

		if not referral then
			return nil
		end

		if entryLookup[index] then
			if index == "Parent" then
				if not dataEntry.parentId or dataEntry.level == 1 then
					return FluxClient:GetPlayerFromUID(dataEntry.UID) -- top level entries belong directly to the player
				end

				return GetParentProxy(userId, dataKey, dataEntry)
			elseif index == "Value" then
				return referral.AbsoluteValue -- the proxy exposes Value, the real value is stored as AbsoluteValue
			end

			return referral[index]
		end

		return dataEntry:FindFirstChild(index) -- anything else is a child name, so entry.Coins works like a normal instance
	end,
}

function CreateProxy(uid: string, level: number, parentId: string?, childrenData: {[string]: string}?): ReadOnlyEntry? -- this is where we create new proxies for any given entry that does not already have their own
	if not uid then warn("Invalid Proxy Creation! No UID!") return end

	local proxy = {
		UID = uid,
		level = level,
		parentId = parentId,
		childrenData = childrenData,
	}

	local userId = FluxClient:GetUserIdFromUID(uid)

	proxyData[userId] = proxyData[userId] or {}
	proxyData[userId][uid] = proxy

	return setmetatable(proxy, metaProxy)
end

function FluxClient:LoadStore(targetPlayer: number, targetStore: string?, retrievalType: RetrievalType, eventRetrieval: {BaseEvents}, attributes: {string}?) -- this is how you tell the server that you want to request a certain player's data
	-- Base properties

	FluxClient.RemoteLoad:FireServer(targetPlayer, targetStore, retrievalType, eventRetrieval, attributes) --The DataFlux module handles the following logic by this point
end

function FluxClient:FindAncestorDataOnStore(playerUserId: number?, storeName: string, ancestorName: string): ReadOnlyEntry? --Directly searches ancestry-level entries (aka. those entries that are located directly below the player instance)
	playerUserId = playerUserId or client.UserId

	if not (loadedStores[playerUserId] and loadedStores[playerUserId][storeName]) then
		return warn("Please load this store first!")
	end

	return FindTopLevelEntry(playerUserId, storeName, ancestorName) or warn("Ancestor not found!")
end

function FluxClient:WaitAncestorDataOnStore(playerUserId: number?, storeName: string, ancestorName: string): ReadOnlyEntry? --same case but yields to guarantee existence
	playerUserId = playerUserId or client.UserId

	if not (loadedStores[playerUserId] and loadedStores[playerUserId][storeName]) then
		warn("Store is yielding, Please load the store first before using this function")
	end

	WaitForStore(playerUserId, storeName)

	return FindTopLevelEntry(playerUserId, storeName, ancestorName) or warn("Ancestor not found!")
end

function FluxClient:FindChildOfAncestor(playerUserId: number?, storeName: string, ancestorName: string, childName: string): ReadOnlyEntry? --reuses FindFirstChild on the ancestor so the child lookup only exists in one place
	local ancestor = FluxClient:FindAncestorDataOnStore(playerUserId, storeName, ancestorName)

	return ancestor and (ancestor:FindFirstChild(childName) or warn("Child not found!"))
end

function FluxClient:WaitChildOfAncestor(playerUserId: number?, storeName: string, ancestorName: string, childName: string): ReadOnlyEntry? --same case but yields
	local ancestor = FluxClient:WaitAncestorDataOnStore(playerUserId, storeName, ancestorName)

	return ancestor and (ancestor:WaitForChild(childName) or warn("Child not found!"))
end

function FluxClient:GetStore(storeName: string): StoreQuery --A chaining method that lets reuse, slightly longer version of the FindAncestorDataOnStore
	local storeQuery = {}

	function storeQuery:OfPlayer(player: Player | number | string): AncestorQuery?
		local userId = ResolveUserId(player) --this makes sure we have a valid user id depending on whatever argument was passed onto the function

		if not userId then return warn("Invalid Player!") end

		local ancestorQuery = {}

		function ancestorQuery:WithAncestor(ancestorName: string): ReadOnlyEntry?
			return FindTopLevelEntry(userId, storeName, ancestorName)
		end

		return ancestorQuery
	end

	function storeQuery:OfPlayerAndYield(player: Player | number | string): AncestorQuery? -- waits for the store first, then reuses OfPlayer so the lookup logic only exists once
		local userId = ResolveUserId(player)

		if not userId then return warn("Invalid Player!") end

		WaitForStore(userId, storeName)

		return storeQuery:OfPlayer(player)
	end

	return storeQuery
end

function FluxClient:LoadAndGetStore(playerUserId: number, storeName: string, retrievalType: RetrievalType?, eventRetrieval: {BaseEvents}?, attributes: {string}?): StoreLevels --A combination of two methods: Load and Wait
	if not (loadedStores[playerUserId] and loadedStores[playerUserId][storeName]) then
		FluxClient:LoadStore(playerUserId, storeName, retrievalType or "Blacklist", eventRetrieval or {}, attributes)
	end

	return WaitForStore(playerUserId, storeName)
end

function FluxClient:UnloadCharacter(targetPlayer: number, targetStore: string) --You tell the server that you no longer want to track a certain player
	FluxClient.RemoteLoad:FireServer(targetPlayer, targetStore, nil, nil, nil, true)

	if loadedStores[targetPlayer] then
		loadedStores[targetPlayer][targetStore] = nil
	end

	proxyData[targetPlayer] = nil
end

local function HandleTransmission(dataEntry: any, location: string, event: string, ...: any) --userId -> store
	local sep = string.split(location, "^%") --location contains all necessary string data (it is formatted by the server) we need to deduce where exactly an entry should be located

	if not sep[4] then warn("invalid location: ", location) return end

	local userId, storeName, entryLevel, entryId = tonumber(sep[1]), sep[2], tonumber(sep[3]), tostring(sep[4])
	local store = loadedStores[userId] and loadedStores[userId][storeName]
	local entry = store and store[entryLevel] and store[entryLevel][entryId]

	if not entry then return end

	-- the local copy is updated first so a listener that reads the entry inside its callback already sees the new data
	if event == states.changed then
		local newValue = ...

		entry.Value = newValue
		entry.AbsoluteValue = newValue -- the proxy reads this one, Value is set too so both names on the raw entry agree
	elseif event == states.childAdded then
		entry.childrenData[dataEntry.UID] = dataEntry.Name
		store[entryLevel + 1] = store[entryLevel + 1] or {}
		store[entryLevel + 1][dataEntry.UID] = dataEntry
	elseif event == states.childRemoved then
		entry.childrenData[dataEntry.UID] = nil

		if store[entryLevel + 1] then
			store[entryLevel + 1][dataEntry.UID] = nil
		end

		-- the removed child's proxy is dropped too, otherwise it would sit in proxyData until the player leaves
		if proxyData[userId] then
			proxyData[userId][dataEntry.UID] = nil
		end
	elseif string.find(event, states.attributeChanged) then
		local attribute = string.split(event, "_")[2]

		if attribute then
			entry.attributes[attribute] = ...
		end
	end

	if typeof(dataEntry) == "table" and not rawArgEvents[event] then
		FireClientEvent(entry.UID, event, CreateProxy(dataEntry.UID, dataEntry.level, dataEntry.parentId, dataEntry.childrenData))
	else
		FireClientEvent(entry.UID, event, ...)
	end
end

local function HandleLoad(storeData: StoreLevels?, targetPlayer: number, targetDataStore: string, removed: boolean?)
	-- a snapshot for a player who already left is ignored, otherwise it would sit in loadedStores until the next sweep
	if not players:GetPlayerByUserId(targetPlayer) then
		warn("Failed to update tracking store!")
		return
	end

	-- the server reuses this remote for unloading, so removed marks the call as a drop and not a new snapshot
	if removed then
		if loadedStores[targetPlayer] then
			loadedStores[targetPlayer][targetDataStore] = nil
		end

		return
	end

	loadedStores[targetPlayer] = loadedStores[targetPlayer] or {}
	loadedStores[targetPlayer][targetDataStore] = storeData
end

function FluxClient.Init() --where we actually initialize the module
	if runService:IsServer() then warn("Inits are disabled in the server, this is a client sided module!") return end

	--the purpose of the initialize is 1.) to actually have these two remotes listen to whatever the server communicates 2.) Load the client itself 3.) Start a slower while loop that can guarantee a sync from time to time
	FluxClient.RemoteTransmission.OnClientEvent:Connect(HandleTransmission)
	FluxClient.RemoteLoad.OnClientEvent:Connect(HandleLoad)

	FluxClient:LoadStore(client.UserId, nil, "Blacklist", {"DescendantAdded", "DescendantRemoved"}, {}) --the client itself automatically loads itself

	task.spawn(function() --we make sure nothing is yielded because of this upcoming loop
		while true do --while loop because it's a slower clean up loop that guarantees sync
			task.wait(5)

			for _, tracked in trackedTables do
				for userId in pairs(tracked) do --userid = {storename = {uid = func}}
					if not players:GetPlayerByUserId(userId) then
						tracked[userId] = nil
					end
				end
			end
		end
	end)
end

return FluxClient
