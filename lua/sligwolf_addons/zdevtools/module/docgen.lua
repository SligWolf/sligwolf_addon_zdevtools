AddCSLuaFile()
local SligWolf_Addons = SligWolf_Addons

if not SLIGWOLF_ADDON then
	SligWolf_Addons.AutoLoadAddon()
	return
end

local SLIGWOLF_ADDON = SLIGWOLF_ADDON

local LIBMustache = SligWolf_Addons.Mustache
local LIBString = SligWolf_Addons.String
local LIBConvar = SligWolf_Addons.Convar
local LIBPrint = SligWolf_Addons.Print
local LIBFile = SligWolf_Addons.File
local LIBNet = SligWolf_Addons.Net

if SERVER then
	LIBNet.AddNetworkString("zdevtools_docgen_serverdata")
end

local function FilterSubHelpList(subHelplist, selectedAddons, tablename, tableout)
	if not subHelplist then
		return
	end

	for _, helpItem in ipairs(subHelplist) do
		local cmdName = helpItem.name
		local addonname = helpItem.addonname

		if not selectedAddons[addonname] then
			continue
		end

		local addonResult = tableout[addonname] or {}
		tableout[addonname] = addonResult

		local addonSubResult = addonResult[tablename] or {}
		addonResult[tablename] = addonSubResult

		local parameters = helpItem.parameters

		parameters.hasMinMax = parameters.min or parameters.max or false
		parameters.hasOptions = parameters.options and not table.IsEmpty(parameters.options)
		parameters.hasHelpSyntax = parameters.helpSyntax and not table.IsEmpty(parameters.helpSyntax)

		if parameters.hasOptions then
			parameters.options[#parameters.options].last = true
		end

		local default = parameters.default ~= nil and tostring(parameters.default) or ""
		local hasDefault = parameters.default ~= nil

		parameters.default = default
		parameters.hasEmptyDefault = default == ""
		parameters.hasDefault = hasDefault

		local newHelpItem = {
			name = cmdName,
			parameters = parameters,
			addonname = addonname,
		}

		table.insert(addonSubResult, newHelpItem)
	end
end

local function FilterHelpList(helplist, addonfilter)
	local result = {}

	local addons = SligWolf_Addons.GetAddonsSorted()
	local selectedAddons = {}

	for _, addon in ipairs(addons) do
		local addonname = addon.Addonname

		if not LIBString.WildcardMatch(addonname, addonfilter) then
			continue
		end

		selectedAddons[addonname] = addonname
	end

	FilterSubHelpList(helplist.sharedConvars, selectedAddons, "sharedConvars", result)
	FilterSubHelpList(helplist.clientConvars, selectedAddons, "clientConvars", result)
	FilterSubHelpList(helplist.commands, selectedAddons, "commands", result)

	return result
end

local function DeDuplicateSubHelpList(subHelplist, tablename, dedupe, tableout)
	if not subHelplist then
		return
	end

	for _, helpItem in ipairs(subHelplist) do
		local cmdName = helpItem.name

		if dedupe[cmdName] then
			continue
		end

		dedupe[cmdName] = true

		local subResult = tableout[tablename] or {}
		tableout[tablename] = subResult

		table.insert(subResult, helpItem)
	end
end

local function DeDuplicateHelpList(helplistServer, helplistClient)
	local dedupe = {}
	local result = {}

	if helplistServer then
		DeDuplicateSubHelpList(helplistServer.sharedConvars, "sharedConvars", dedupe, result)
		DeDuplicateSubHelpList(helplistServer.clientConvars, "clientConvars", dedupe, result)
		DeDuplicateSubHelpList(helplistServer.commands, "commands", dedupe, result)
	end

	if helplistClient then
		DeDuplicateSubHelpList(helplistClient.sharedConvars, "sharedConvars", dedupe, result)
		DeDuplicateSubHelpList(helplistClient.clientConvars, "clientConvars", dedupe, result)
		DeDuplicateSubHelpList(helplistClient.commands, "commands", dedupe, result)
	end

	return result
end

local function RunDocGeneratorCmd(ply, cmd, args)
	local addonfilter = string.lower(string.Trim(tostring(args[1] or "")))

	if addonfilter == "" or addonfilter == "all" then
		addonfilter = "*"
	end

	local helplist = LIBConvar.GetCommandHelpList()
	local filteredHelpListServer = FilterHelpList(helplist, addonfilter)

	LIBNet.Start("zdevtools_docgen_serverdata")
		net.WriteString(addonfilter)
		LIBNet.WriteTable(filteredHelpListServer)
	LIBNet.Send(ply)
end

LIBConvar.AddCommand("dev_sligwolf_zdevtools_docgen_generate", {
	flags = bit.bor(FCVAR_DONTRECORD, FCVAR_GAMEDLL),
	role = LIBConvar.ROLE_HOST_PLAYER,

	callback = RunDocGeneratorCmd,

	help = "Generate Addon documentations.",
	helpSyntax = {
		"[<addon wildcard|*>]",
	}
})

if CLIENT then
	local function ReadTemplate(templateName)
		local fileNameTemplate = LIBFile.Join("docgen", templateName)

		local fileNameTemplateAbsolute = LIBFile.GetAbsolutePath(fileNameTemplate, SLIGWOLF_ADDON, LIBFile.REALM_DATA_STATIC)
		local template = LIBFile.Read(fileNameTemplate, SLIGWOLF_ADDON, LIBFile.REALM_DATA_STATIC) or ""

		if template == "" then
			LIBPrint.Print(
				"ReadTemplate: Template '%s' not found or empty",
				fileNameTemplateAbsolute
			)

			return
		end

		return template
	end

	local function GenerateHelpText(templateName, template, addonname, data, partials)
		LIBMustache.ClearCache()

		local generated = LIBMustache.Render(template, data, partials)

		generated = LIBString.NormalizeNewlines(generated, "\r\n")

		local fileNameGenerated = LIBFile.Join("docgen", templateName)
		local fileNameGeneratedAbsolute = LIBFile.GetAbsolutePath(fileNameGenerated, SLIGWOLF_ADDON, LIBFile.REALM_DATA_STATIC)
		local success = LIBFile.Write(fileNameGenerated, generated, SLIGWOLF_ADDON)

		if success then
			LIBPrint.Print("GenerateHelpText: Written to 'data/%s'.", fileNameGeneratedAbsolute)
		else
			LIBPrint.Print("GenerateHelpText: Could not Write to 'data/%s'", fileNameGeneratedAbsolute)
		end
	end

	LIBNet.Receive("zdevtools_docgen_serverdata", function(len)
		local addonfilter = net.ReadString()
		local filteredHelpListServer = LIBNet.ReadTable()

		local helplist = LIBConvar.GetCommandHelpList()
		local filteredHelpListClient = FilterHelpList(helplist, addonfilter)

		local template = ReadTemplate("workshop/template.mst.txt")
		local partialConsoleItem = ReadTemplate("workshop/partials/console-item.mst.txt")

		local addons = {}

		for addonname, _ in pairs(filteredHelpListServer) do
			addons[addonname] = addonname
		end

		for addonname, _ in pairs(filteredHelpListClient) do
			addons[addonname] = addonname
		end

		for _, addonname in pairs(addons) do
			local filteredAddonHelpServer = filteredHelpListServer[addonname]
			local filteredAddonHelpClient = filteredHelpListClient[addonname]

			local filteredAddonHelp = DeDuplicateHelpList(filteredAddonHelpServer, filteredAddonHelpClient)

			if not filteredAddonHelp or table.IsEmpty(filteredAddonHelp) then
				continue
			end

			local console = {
				sharedConvars = filteredAddonHelp.sharedConvars,
				clientConvars = filteredAddonHelp.clientConvars,
				commands = filteredAddonHelp.commands,
				hasSharedConvars = filteredAddonHelp.sharedConvars and not table.IsEmpty(filteredAddonHelp.sharedConvars),
				hasClientConvars = filteredAddonHelp.clientConvars and not table.IsEmpty(filteredAddonHelp.clientConvars),
				hasCommands = filteredAddonHelp.commands and not table.IsEmpty(filteredAddonHelp.commands),
			}

			local data = {
				addonname = addonname,
				console = console,
				nbsp = function(txt, rdr)
					local count = tonumber(rdr(txt)) or 1
					return string.rep("\xC2\xA0", count)
				end,
				stripIndent = function(txt, rdr)
					local rendered = rdr(txt)

					rendered = rendered:gsub("^[ \t]+", ""):gsub("\n[ \t]+", "\n") -- leading spaces
					rendered = rendered:gsub("[ \t]+(\r?\n)", "%1"):gsub("[ \t]+$", "") -- trailing spaces

					return rendered
				end,
				bbNoparse = function(txt, rdr)
					local rendered = rdr(txt)

					if not string.find(rendered, "[%[%]]") then
						return rendered
					end

					rendered = string.format("[noparse]%s[/noparse]", rendered)
					return rendered
				end,
			}

			data.test = util.TableToJSON(data, true)

			local partials = {
				partialConsoleItem = partialConsoleItem
			}

			GenerateHelpText("workshop/" .. addonname .. ".txt", template, addonname, data, partials)
		end
	end)
end

return true

