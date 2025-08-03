-- AI is moral if used for entertainment purposes ONLY! so stop crying about it.
-- Made with Claude 4 & Cursor app

TOOL.Category = "Render"
TOOL.Name = "#tool.subcolor.name"
TOOL.Description = "Apply colors to individual submaterials of models"

-- Initialize a namespace for the addon to track entities
Subcolor = Subcolor or {}
Subcolor.TrackedEntities = Subcolor.TrackedEntities or {}

if CLIENT then
	language.Add( "tool.subcolor.name", "SubColor" )
	language.Add( "tool.subcolor.desc", "Apply colors to individual submaterials of models. Use mouse wheel to select submaterial index." )
	language.Add( "tool.subcolor.left", "Apply selected color to current submaterial/entity" )
	language.Add( "tool.subcolor.right", "Copy color from current submaterial/entity" )
	language.Add( "tool.subcolor.reload", "Reset color to default (white)" )
	language.Add( "tool.subcolor.help", "Select colors and apply them to specific submaterials. Use mouse wheel to cycle through submaterial indices. Index 0 applies to the entire entity." )
end

-- Client ConVars for color and selection
TOOL.ClientConVar[ "r" ] = 255
TOOL.ClientConVar[ "g" ] = 255
TOOL.ClientConVar[ "b" ] = 255
TOOL.ClientConVar[ "a" ] = 255
TOOL.ClientConVar[ "index" ] = 0
TOOL.ClientConVar[ "mode" ] = "0"
TOOL.ClientConVar[ "fx" ] = "0"

TOOL.Information = {
	{ name = "left" },
	{ name = "right" },
	{ name = "reload" }
}

-- Network strings for color syncing
if SERVER then
	util.AddNetworkString("subcolor_apply")
	
	-- Server-side hook to detect material changes and invalidate cache
	local ENT = FindMetaTable("Entity")
	local oldSetSubMaterial = ENT.SetSubMaterial
	
	function ENT:SetSubMaterial(index, material)
		-- Call the original function
		local result = oldSetSubMaterial(self, index, material)
		
		-- Invalidate cache if this entity has subcolors (notify clients)
		if self._subcolors and table.Count(self._subcolors) > 0 then
			-- Send cache invalidation to all clients
			net.Start("subcolor_apply")
			net.WriteEntity(self)
			net.WriteInt(-1, 16) -- Special index -1 for cache invalidation
			net.WriteBool(true) -- Reset flag
			net.Broadcast()
		end
		
		return result
	end
end

-- Advanced color system based on adv_colour.lua approach
local ENT = FindMetaTable("Entity")

-- Add SetSubColor function to all entities
function ENT:SetSubColor(ind, color)
	self._subcolors = self._subcolors or {}
	self._subcolors[ind] = color

	-- Manage tracking table
	local hasColors = false
	for _, _ in pairs(self._subcolors) do
		if _ then hasColors = true; break end
	end

	if hasColors and not Subcolor.TrackedEntities[self] then
		Subcolor.TrackedEntities[self] = true
	elseif not hasColors and Subcolor.TrackedEntities[self] then
		Subcolor.TrackedEntities[self] = nil
	end
	
	if SERVER then
		net.Start("subcolor_apply")
		net.WriteEntity(self)
		net.WriteInt(ind, 16)
		net.WriteBool(not color and true or false)
		if color then 
			net.WriteColor(color) 
		end
		net.Broadcast()
	end
end

if CLIENT then
	-- Network receiver
	net.Receive("subcolor_apply", function()
		local ent, ind, reset = net.ReadEntity(), net.ReadInt(16), net.ReadBool()
		local color = nil
		
		if not IsValid(ent) then return end
		
		-- Special case: index -1 means cache invalidation
		if ind == -1 then
			ent._subcolors_cache = nil
			ent._subcolors_cache_paths = nil
			return
		end
		
		-- Read color if not a reset
		if not reset then
			color = net.ReadColor()
		end
		
		ent._subcolors = ent._subcolors or {}
		ent._subcolors[ind] = !reset and color or nil

		-- Manage tracking table
		local hasColors = false
		for _, _ in pairs(ent._subcolors) do
			if _ then hasColors = true; break end
		end

		if hasColors and not Subcolor.TrackedEntities[ent] then
			Subcolor.TrackedEntities[ent] = true
		elseif not hasColors and Subcolor.TrackedEntities[ent] then
			Subcolor.TrackedEntities[ent] = nil
		end

		ent._subcolors_flush = true
	end)
	
	-- Hook to detect when entity materials change (to invalidate cache)
	local ENT = FindMetaTable("Entity")
	local oldSetSubMaterial = ENT.SetSubMaterial
	
	function ENT:SetSubMaterial(index, material)
		-- Call the original function
		local result = oldSetSubMaterial(self, index, material)
		
		-- Invalidate cache if this entity has subcolors
		if self._subcolors and table.Count(self._subcolors) > 0 then
			self._subcolors_cache = nil
			self._subcolors_cache_paths = nil
		end
		
		return result
	end

	local null = Material("null")

	-- Main rendering hook - this is where the magic happens
	hook.Add("PreDrawOpaqueRenderables", "subcolor", function(depth, skybox)
		for v, _ in pairs(Subcolor.TrackedEntities) do
			if IsValid(v) and !v:IsPlayer() and v._subcolors and table.Count(v._subcolors) > 0 then
				
				-- Cache original materials and check for changes
				local currentMaterials = v:GetMaterials()
				if not currentMaterials then
					continue
				end
				
				local needsCacheUpdate = false
				
				if v._subcolors_cache == nil then
					needsCacheUpdate = true
				else
					-- Check if the number of materials changed
					if table.Count(currentMaterials) != table.Count(v._subcolors_cache_paths or {}) then
						needsCacheUpdate = true
					else
						-- Check if any material paths changed
						for i, matPath in pairs(currentMaterials) do
							if v._subcolors_cache_paths[i-1] != matPath then
								needsCacheUpdate = true
								break
							end
						end
					end
				end
				
				if needsCacheUpdate then
					local mat = {}
					local paths = {}
					for k, matPath in pairs(currentMaterials) do
						if matPath and matPath != "" then
							-- Get the actual submaterial that's currently applied
							local actualMat = v:GetSubMaterial(k-1)
							if actualMat and actualMat != "" then
								-- Use the applied submaterial
								mat[k-1] = Material(actualMat)
								paths[k-1] = actualMat
							else
								-- Use the original material
								mat[k-1] = Material(matPath)
								paths[k-1] = matPath
							end
						end
					end
					v._subcolors_cache = mat
					v._subcolors_cache_paths = paths
				end
				
				-- Hide ALL submaterials that have custom colors first
				if v._subcolors_cache then
					for index, mat in pairs(v._subcolors_cache) do
						if v._subcolors[index] then
							if v._subcolors_flush then 
								v:SetSubMaterial(index, nil) 
							end
							render.MaterialOverrideByIndex(index, null)
						end
					end
				end
				
				v._subcolors_flush = false
				
				local entityColor = v:GetColor()
				
				-- Draw each submaterial individually (following adv_colour approach)
				if v._subcolors_cache then
					for index, mat in pairs(v._subcolors_cache) do
						if v._subcolors[index] then
							-- This submaterial has a custom color
							local color = v._subcolors[index]
							render.SetColorModulation(color.r/255, color.g/255, color.b/255)
							render.SetBlend(color.a/255)
							
							-- Show only this submaterial
							render.MaterialOverrideByIndex(index, mat)
							
							-- Draw the model
							v:DrawModel()
							
							-- Reset color and hide all submaterials again
							render.SetColorModulation(1, 1, 1)
							render.SetBlend(1)
							
							for resetIndex, resetMat in pairs(v._subcolors_cache) do
								render.MaterialOverrideByIndex(resetIndex, null)
							end
						end
					end
					
					-- Draw normal submaterials (those without custom colors)
					render.SetColorModulation(entityColor.r/255, entityColor.g/255, entityColor.b/255)
					render.SetBlend(entityColor.a/255)
					
					for index, mat in pairs(v._subcolors_cache) do
						if !v._subcolors[index] then
							render.MaterialOverrideByIndex(index, mat)
						end
					end
					
					v:DrawModel()
					
					-- Reset everything
					render.SetColorModulation(1, 1, 1)
					render.SetBlend(1)
					
					for index, mat in pairs(v._subcolors_cache) do
						render.MaterialOverrideByIndex(index, nil)
					end
				end
				
				-- Hide the default model rendering
				v._subcolors_resetmat = v:GetMaterial()
				v:SetMaterial(null:GetName())
			end
		end
	end)
	
	-- Restore materials after rendering
	hook.Add("PostDrawOpaqueRenderables", "subcolor", function(depth, skybox)
		for v, _ in pairs(Subcolor.TrackedEntities) do
			if IsValid(v) and !v:IsPlayer() and v._subcolors and table.Count(v._subcolors) > 0 then
				v:SetMaterial(v._subcolors_resetmat or "")
			end
		end
	end)
	
	-- Periodic cleanup of stale cache entries
	local lastCleanup = 0
	hook.Add("Think", "subcolor_cleanup", function()
		local time = RealTime()
		if time - lastCleanup > 30 then -- Clean up every 30 seconds
			lastCleanup = time
			for k, v in pairs(ents.GetAll()) do
				if v._subcolors_cache and (!v._subcolors or table.Count(v._subcolors) == 0) then
					-- Entity has cache but no colors, remove stale cache
					v._subcolors_cache = nil
					v._subcolors_cache_paths = nil
				end
			end
		end
	end)
end

-- Sync colors for new players (SERVER-side)
if SERVER then
	hook.Add("PlayerInitialSpawn", "subcolor", function(ply)
		for v, _ in pairs(Subcolor.TrackedEntities) do
			if IsValid(v) and v._subcolors and table.Count(v._subcolors) > 0 then
				for i, color in pairs(v._subcolors) do
					net.Start("subcolor_apply")
					net.WriteEntity(v)
					net.WriteInt(i, 16)
					net.WriteBool(false)
					net.WriteColor(color)
					net.Send(ply)
				end			
			end
		end
	end)
end

--
-- Duplicator function for sub-colors
--
local function SetSubColor( Player, Entity, Data )
	if ( SERVER ) then
		-- Store the data on the entity
		Entity.SubColorOverrides = Entity.SubColorOverrides or {}
		
		-- Clear existing overrides
		for i = 0, 15 do
			Entity.SubColorOverrides[i] = nil
		end
		
		-- Apply new color data
		local colorCount = 0
		for i=0,15 do
			local si = "SubColorOverride_"..tostring(i)
			if Data[si] then
				Entity.SubColorOverrides[i] = Data[si]
				colorCount = colorCount + 1
			end
		end
		
		-- Network to all clients
		if colorCount > 0 then
			net.Start("subcolor_sync")
			net.WriteEntity(Entity)
			net.WriteUInt(colorCount, 8)
			
			for i = 0, 15 do
				if Entity.SubColorOverrides[i] then
					local colorData = Entity.SubColorOverrides[i]
					net.WriteUInt(i, 8)
					net.WriteUInt(colorData.r, 8)
					net.WriteUInt(colorData.g, 8)
					net.WriteUInt(colorData.b, 8)
					net.WriteUInt(colorData.a, 8)
				end
			end
			
			net.Broadcast()
		end
		
		duplicator.ClearEntityModifier( Entity, "subcolor")
		if (table.Count(Data) > 0) then 
			duplicator.StoreEntityModifier( Entity, "subcolor", Data ) 
		end
	end

	return true
end

-- Duplicator support
local function RestoreSubColors(Player, Entity, Data)
	if !IsValid(Entity) then return end
	
	-- Restore each submaterial color
	for key, colorData in pairs(Data) do
		if string.StartWith(key, "SubColorOverride_") then
			local index = tonumber(string.sub(key, 18)) -- Remove "SubColorOverride_"
			if index and colorData then
				local color = Color(colorData.r, colorData.g, colorData.b, colorData.a)
				Entity:SetSubColor(index, color)
			end
		end
	end
end

if SERVER then
	duplicator.RegisterEntityModifier( "subcolor", RestoreSubColors )
end

-- Function to update a specific submaterial color
local function UpdateSubColor(Player, Entity, Index, ColorData)
	local Mats = Entity:GetMaterials()
	local MatCount = table.Count(Mats)
	if Index < 0 or Index >= MatCount then return end
	
	if SERVER then
		-- Use the new SetSubColor method
		if ColorData then
			local color = Color(ColorData.r, ColorData.g, ColorData.b, ColorData.a)
			Entity:SetSubColor(Index, color)
		else
			Entity:SetSubColor(Index, nil) -- Reset color
		end
		
		-- Update duplicator data
		Entity.SubColorOverrides = Entity.SubColorOverrides or {}
		Entity.SubColorOverrides[Index] = ColorData
		
		local Data = {}
		for i, colorData in pairs(Entity.SubColorOverrides or {}) do
			if colorData then
				Data["SubColorOverride_"..tostring(i)] = colorData
			end
		end
		
		duplicator.ClearEntityModifier( Entity, "subcolor")
		if (table.Count(Data) > 0) then 
			duplicator.StoreEntityModifier( Entity, "subcolor", Data ) 
		end
	end
	
	return true		
end

-- Function to set global entity color (when index is 0)
local function SetGlobalColor( Player, Entity, ColorData )
	if ( SERVER ) then
		-- If trying to make transparent, set appropriate render mode
		if ( ColorData.Color && ColorData.Color.a < 255 && ColorData.RenderMode == RENDERMODE_NORMAL ) then
			ColorData.RenderMode = RENDERMODE_TRANSCOLOR
		end

		if ( ColorData.Color ) then 
			Entity:SetColor( Color( ColorData.Color.r, ColorData.Color.g, ColorData.Color.b, ColorData.Color.a ) ) 
		end
		if ( ColorData.RenderMode ) then 
			Entity:SetRenderMode( ColorData.RenderMode ) 
		end
		if ( ColorData.RenderFX ) then 
			Entity:SetKeyValue( "renderfx", ColorData.RenderFX ) 
		end

		duplicator.StoreEntityModifier( Entity, "colour", ColorData )
	end
	return true
end

--
-- Left click applies the current color
--
function TOOL:LeftClick( trace )
	if ( !IsValid( trace.Entity ) ) then return end

	if ( CLIENT ) then return true end
	
	local ent = trace.Entity
	if ( IsValid( ent.AttachedEntity ) ) then ent = ent.AttachedEntity end

	local r = self:GetClientNumber( "r", 255 )
	local g = self:GetClientNumber( "g", 255 )
	local b = self:GetClientNumber( "b", 255 )
	local a = self:GetClientNumber( "a", 255 )
	local fx = self:GetClientNumber( "fx", 0 )
	local mode = self:GetClientNumber( "mode", 0 )
	local index = self:GetClientNumber( "index", 0 )
	
	local colorData = {
		Color = Color( r, g, b, a ),
		RenderMode = mode,
		RenderFX = fx,
		r = r, g = g, b = b, a = a
	}
	
	if index < 1 then
		-- Global entity color
		SetGlobalColor( self:GetOwner(), ent, colorData )
	else
		-- Specific submaterial color
		UpdateSubColor( self:GetOwner(), ent, index-1, colorData )
	end	
	
	return true
end

--
-- Right click copies the current color
--
function TOOL:RightClick( trace )
	if ( !IsValid( trace.Entity ) ) then return end

	if ( CLIENT ) then return true end
	
	local ent = trace.Entity
	if ( IsValid( ent.AttachedEntity ) ) then ent = ent.AttachedEntity end
	
	local index = self:GetClientNumber( "index", 0 )
	local clr = ent:GetColor()
	
	-- Get color from specific submaterial if index > 0
	if index > 0 and ent._subcolors and ent._subcolors[index-1] then
		clr = ent._subcolors[index-1]
	elseif index > 0 then
		-- If no stored color data, use white as default for submaterials
		clr = Color(255, 255, 255, 255)
	end
	
	self:GetOwner():ConCommand( "subcolor_r " .. clr.r )
	self:GetOwner():ConCommand( "subcolor_g " .. clr.g )
	self:GetOwner():ConCommand( "subcolor_b " .. clr.b )
	self:GetOwner():ConCommand( "subcolor_a " .. clr.a )
	self:GetOwner():ConCommand( "subcolor_fx " .. ent:GetRenderFX() )
	self:GetOwner():ConCommand( "subcolor_mode " .. ent:GetRenderMode() )

	return true
end

--
-- Reload resets the color
--
function TOOL:Reload( trace )
	if ( !IsValid( trace.Entity ) ) then return end

	if ( CLIENT ) then return true end
	
	local ent = trace.Entity
	if ( IsValid( ent.AttachedEntity ) ) then ent = ent.AttachedEntity end
	
	local index = self:GetClientNumber( "index", 0 )
	
	if index < 1 then
		-- Reset global color
		SetGlobalColor( self:GetOwner(), ent, { Color = Color( 255, 255, 255, 255 ), RenderMode = 0, RenderFX = 0 } )
	else
		-- Reset specific submaterial color
		UpdateSubColor( self:GetOwner(), ent, index-1, nil )
	end
	
	return true
end

-- Helper function to get active tool (for single player fix)
local function get_active_tool(ply, tool)
	local activeWep = ply:GetActiveWeapon()
	if not IsValid(activeWep) or activeWep:GetClass() ~= "gmod_tool" or activeWep.Mode ~= tool then return end
	return activeWep:GetToolObject(tool)
end

-- Note: No special single player networking needed as we use proper net messages now

-- CLIENT-SIDE CODE
if CLIENT then
	TOOL.AimEnt = nil
	TOOL.HudData = {}
	TOOL.SelIndx = 1

	-- Scroll functionality to select submaterials
	function TOOL:Scroll(trace, dir)
		if !IsValid(self.AimEnt) then return end
		local Mats = self.AimEnt:GetMaterials()
		local MatCount = table.Count(Mats)
		local oldIndex = self.SelIndx
		self.SelIndx = self.SelIndx + dir
		if(self.SelIndx < 0) then self.SelIndx = MatCount end
		if(self.SelIndx > MatCount) then self.SelIndx = 0 end
		RunConsoleCommand("subcolor_index", tostring(self.SelIndx))
		return true
	end
	
	function TOOL:ScrollUp(trace) return self:Scroll(trace, -1) end
	function TOOL:ScrollDown(trace) return self:Scroll(trace, 1) end

	-- Hook for mouse wheel scrolling
	local function hookfunc( ply, bind, pressed )
		if not pressed then return end
		if bind == "invnext" then
			local tool = get_active_tool(ply, "subcolor")
			if not tool then return end
			return tool:ScrollDown(ply:GetEyeTraceNoCursor())
		elseif bind == "invprev" then
			local tool = get_active_tool(ply, "subcolor")
			if not tool then return end
			return tool:ScrollUp(ply:GetEyeTraceNoCursor())
		end
	end
	
	if game.SinglePlayer() then
		timer.Simple(5, function() 
			hook.Add( "PlayerBindPress", "subcolor_tool_playerbindpress", hookfunc ) 
		end)
	else
		hook.Add( "PlayerBindPress", "subcolor_tool_playerbindpress", hookfunc )
	end

	-- Think function to update HUD data
	function TOOL:Think()
		local ent = LocalPlayer():GetEyeTraceNoCursor().Entity
		if ( IsValid( ent.AttachedEntity ) ) then ent = ent.AttachedEntity end
		
		if self.AimEnt ~= ent then
			self.AimEnt = ent
			if IsValid(self.AimEnt) then
				self.SelIndx = 0
				RunConsoleCommand("subcolor_index", tostring(self.SelIndx))
				self.HudData.Mats = self.AimEnt:GetMaterials()
			end
		end
		
		-- Sync client index with server ConVar
		local serverIndex = GetConVarNumber("subcolor_index") or 0
		if self.SelIndx ~= serverIndex then
			self.SelIndx = serverIndex
		end

		if IsValid(self.AimEnt) then
			self.HudData.CurMats = table.Copy(self.HudData.Mats)
			self.HudData.GlobalColor = self.AimEnt:GetColor()
			
			-- Get submaterial colors if available
			self.HudData.SubColors = {}
			
			-- Check for colored submaterials using the new system
			if self.AimEnt._subcolors then
				for i = 0, table.Count(self.HudData.Mats) - 1 do
					if self.AimEnt._subcolors[i] then
						-- Use the actual color if available
						self.HudData.SubColors[i+1] = self.AimEnt._subcolors[i]
					end
				end
			end
		end
	end

	-- HUD drawing function
	function TOOL:DrawHUD()
		if not IsValid(self.AimEnt) then return end

		-- Left panel - Material list
		local Rg = ScrW()/2 - 50
		local MaxW = 0
		local TextH = 0
		surface.SetFont("ChatFont")
		local Hdr = tostring(self.AimEnt) .. ": " .. tostring(table.Count(self.HudData.Mats)) .. " materials"
		MaxW, TextH = surface.GetTextSize(Hdr)
		local HdrH = TextH + 5
		
		for _, s in pairs(self.HudData.CurMats) do
			local ts, _ = surface.GetTextSize(s)
			if MaxW < ts then MaxW = ts end
		end
		
		local LH = 4*2 + HdrH + TextH*(1 + table.Count(self.HudData.Mats))
		local LW = 4*2 + MaxW
		local LL = Rg - LW
		local LT = ScrH()/2 - LH/2
		
		-- Background
		surface.SetDrawColor(Color(64, 64, 95, 191))
		surface.DrawRect(LL, LT, LW, LH)
		
		-- Header
		surface.SetTextColor(Color(255, 255, 255, 255))
		surface.SetTextPos(LL+4, LT+4)
		surface.DrawText(Hdr)
		surface.SetDrawColor(Color(255, 255, 255, 255))
		surface.DrawLine(LL+3, LT+4+TextH+3, Rg-3, LT+4+TextH+3)

		-- Selection highlight
		surface.SetDrawColor(Color(0, 127, 0, 191))
		surface.DrawRect(LL+3, LT+4+HdrH+TextH*self.SelIndx, LW-3-3, TextH)
		
		-- Global color indicator
		local globalText = "Global Color"
		local globalColor = self.HudData.GlobalColor or Color(255, 255, 255, 255)
		surface.SetTextColor(globalColor)
		surface.SetTextPos(LL+4, LT+4+HdrH)
		surface.DrawText(globalText)

		-- Material list with color indicators
		for i, s in pairs(self.HudData.CurMats) do
			local subColor = self.HudData.SubColors and self.HudData.SubColors[i] 
			if subColor then 
				surface.SetTextColor(subColor) 
			else 
				surface.SetTextColor(Color(255, 255, 255, 255)) 
			end
			surface.SetTextPos(LL+4, LT+4+HdrH+TextH*i)
			surface.DrawText(s)
		end
		
		-- Right panel - Color info
		local r = GetConVarNumber("subcolor_r") or 255
		local g = GetConVarNumber("subcolor_g") or 255
		local b = GetConVarNumber("subcolor_b") or 255
		local a = GetConVarNumber("subcolor_a") or 255
		
		local IL = ScrW()/2 + 50
		local IW = 200
		local IH = 140  -- Increased height for debug info
		local IT = ScrH()/2 - IH/2
		
		-- Background
		surface.SetDrawColor(Color(64, 64, 95, 191))
		surface.DrawRect(IL, IT, IW, IH)
		
		-- Color preview
		surface.SetDrawColor(Color(r, g, b, a))
		surface.DrawRect(IL+10, IT+10, 60, 60)
		
		-- Color values
		surface.SetTextColor(Color(255, 255, 255, 255))
		surface.SetTextPos(IL+80, IT+10)
		surface.DrawText("R: " .. r)
		surface.SetTextPos(IL+80, IT+25)
		surface.DrawText("G: " .. g)
		surface.SetTextPos(IL+80, IT+40)
		surface.DrawText("B: " .. b)
		surface.SetTextPos(IL+80, IT+55)
		surface.DrawText("A: " .. a)
		
		-- Current selection info
		surface.SetTextPos(IL+10, IT+80)
		local currentIndex = GetConVarNumber("subcolor_index") or 0
		if self.SelIndx == 0 then
			surface.DrawText("Mode: Global Color (Index: " .. currentIndex .. ")")
		else
			surface.DrawText("Mode: SubMaterial " .. (self.SelIndx-1) .. " (Index: " .. currentIndex .. ")")
		end
		
		surface.SetTextPos(IL+10, IT+95)
		surface.DrawText("Wheel: Select | LMB: Apply | RMB: Copy | R: Reset")
		
		-- Debug info
		surface.SetTextPos(IL+10, IT+105)
		surface.DrawText("MatCount: " .. table.Count(self.HudData.Mats or {}))
	end
end

-- Build the control panel
local ConVarsDefault = TOOL:BuildConVarList()

function TOOL.BuildCPanel( CPanel )
	CPanel:Help( "#tool.subcolor.desc" )
	CPanel:ToolPresets( "subcolor", ConVarsDefault )

	CPanel:ColorPicker( "Color", "subcolor_r", "subcolor_g", "subcolor_b", "subcolor_a" )

	CPanel:ComboBoxMulti( "Render Mode", list.Get( "SubColorRenderModes" ) )
	CPanel:ComboBoxMulti( "Render FX", list.Get( "SubColorRenderFX" ) )
	
	CPanel:Help( "Mouse wheel selects submaterial index. Index 0 = entire entity, 1+ = specific submaterials." )
	CPanel:NumSlider( "Submaterial Index", "subcolor_index", 0, 15, 0 )
	CPanel:Help( "LMB: Apply color | RMB: Copy color | Reload: Reset to white" )
end

-- Set up render mode and FX lists
list.Set( "SubColorRenderModes", "#rendermode.normal", { subcolor_mode = 0 } )
list.Set( "SubColorRenderModes", "#rendermode.transcolor", { subcolor_mode = 1 } )
list.Set( "SubColorRenderModes", "#rendermode.transtexture", { subcolor_mode = 2 } )
list.Set( "SubColorRenderModes", "#rendermode.glow", { subcolor_mode = 3 } )
list.Set( "SubColorRenderModes", "#rendermode.transalpha", { subcolor_mode = 4 } )
list.Set( "SubColorRenderModes", "#rendermode.transadd", { subcolor_mode = 5 } )
list.Set( "SubColorRenderModes", "#rendermode.transalphaadd", { subcolor_mode = 8 } )
list.Set( "SubColorRenderModes", "#rendermode.worldglow", { subcolor_mode = 9 } )

list.Set( "SubColorRenderFX", "#renderfx.none", { subcolor_fx = 0 } )
list.Set( "SubColorRenderFX", "#renderfx.pulseslow", { subcolor_fx = 1 } )
list.Set( "SubColorRenderFX", "#renderfx.pulsefast", { subcolor_fx = 2 } )
list.Set( "SubColorRenderFX", "#renderfx.pulseslowwide", { subcolor_fx = 3 } )
list.Set( "SubColorRenderFX", "#renderfx.pulsefastwide", { subcolor_fx = 4 } )
list.Set( "SubColorRenderFX", "#renderfx.fadeslow", { subcolor_fx = 5 } )
list.Set( "SubColorRenderFX", "#renderfx.fadefast", { subcolor_fx = 6 } )
list.Set( "SubColorRenderFX", "#renderfx.solidslow", { subcolor_fx = 7 } )
list.Set( "SubColorRenderFX", "#renderfx.solidfast", { subcolor_fx = 8 } )
list.Set( "SubColorRenderFX", "#renderfx.strobeslow", { subcolor_fx = 9 } )
list.Set( "SubColorRenderFX", "#renderfx.strobefast", { subcolor_fx = 10 } )
list.Set( "SubColorRenderFX", "#renderfx.strobefaster", { subcolor_fx = 11 } )
list.Set( "SubColorRenderFX", "#renderfx.flickerslow", { subcolor_fx = 12 } )
list.Set( "SubColorRenderFX", "#renderfx.flickerfast", { subcolor_fx = 13 } )
list.Set( "SubColorRenderFX", "#renderfx.distort", { subcolor_fx = 15 } )
list.Set( "SubColorRenderFX", "#renderfx.hologram", { subcolor_fx = 16 } )
list.Set( "SubColorRenderFX", "#renderfx.pulsefastwider", { subcolor_fx = 24 } )