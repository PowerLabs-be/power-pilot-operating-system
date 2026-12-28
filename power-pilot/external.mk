# Power Pilot adds no packages, it only renames the texts of the host CLI.
define HA_CLI_POWERPILOT_BRAND
	$(BR2_EXTERNAL_POWERPILOT_PATH)/scripts/brand-cli.sh $(@D)
endef
HA_CLI_POST_PATCH_HOOKS += HA_CLI_POWERPILOT_BRAND
