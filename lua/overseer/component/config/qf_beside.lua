-- overseer component (config): after a task finishes, show its parsed errors
-- next to the build output, or clear them away on success. See config/build_panel.lua.
-- Use together with on_output_quickfix (which fills the list without opening it).
---@type overseer.ComponentFileDefinition
return {
	desc = "Open the quickfix beside the build output on failure; close it on success",
	editable = false,
	serializable = true,
	constructor = function()
		return {
			on_complete = function(_, _, status)
				-- Let on_output_quickfix finish filling the list first.
				vim.defer_fn(function()
					local panel = require("config.build_panel")
					if status == "FAILURE" and #vim.fn.getqflist() > 0 then
						panel.open_qf_beside()
					elseif status == "SUCCESS" then
						panel.close_qf()
					end
				end, 50)
			end,
		}
	end,
}
