include $(sort $(wildcard $(BR2_EXTERNAL_POWERPILOT_PATH)/package/*/*.mk))

# Rename the texts of the host CLI
define HA_CLI_POWERPILOT_BRAND
	$(BR2_EXTERNAL_POWERPILOT_PATH)/scripts/brand-cli.sh $(@D)
endef
HA_CLI_POST_PATCH_HOOKS += HA_CLI_POWERPILOT_BRAND

# Did our kernel options arrive?
define LINUX_POWERPILOT_CHECK_CONFIG
	$(BR2_EXTERNAL_POWERPILOT_PATH)/scripts/check-kernel-config.sh $(@D)/.config \
		$(filter $(BR2_EXTERNAL_POWERPILOT_PATH)/%,$(LINUX_KCONFIG_FRAGMENT_FILES))
endef
LINUX_POST_CONFIGURE_HOOKS += LINUX_POWERPILOT_CHECK_CONFIG
