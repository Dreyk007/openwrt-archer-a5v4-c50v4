#
# This is free software, licensed under the Apache License, Version 2.0 .
#

include $(TOPDIR)/rules.mk

LUCI_TITLE:=LuCI firmware update check for the Archer A5 v4 / C50 v4 build
LUCI_DESCRIPTION:=Checks the GitHub releases of this build, shows a notice on the Overview page \
	and installs a new release from LuCI (System -> Archer A5 v4 / C50 v4 build updates).
LUCI_DEPENDS:=+luci-base +rpcd-mod-ucode +ucode-mod-fs +ucode-mod-uci +curl +ca-bundle
LUCI_URL:=https://github.com/Dreyk007/openwrt-archer-a5v4-c50v4
LUCI_MAINTAINER:=Dreyk007

define Package/luci-app-fwupdate/config
config FWUPDATE_SUPPORT_URL
	string "Support link"
	default ""
	help
	  The project's support page, shown as one line on the update page until a
	  release.json names another one. Empty: no line.
endef

PKG_LICENSE:=Apache-2.0
# A change of the support link reruns the prepare step (which writes build.json into the
# prepared tree) and rebuilds the package; luci.mk appends its own list to the second one.
PKG_PREPARED_DEPENDS:=CONFIG_FWUPDATE_SUPPORT_URL
PKG_CONFIG_DEPENDS:=CONFIG_FWUPDATE_SUPPORT_URL

# The build value /usr/share/fwupdate/build.json that the updater reads at run time, written
# into the prepared root tree right after luci.mk copied it (Build/Prepare/<name> is its hook);
# the standard LuCI install then ships the file. The build stops when the link is neither
# empty nor an https URL.
FWUPDATE_SUPPORT:=$(call qstrip,$(CONFIG_FWUPDATE_SUPPORT_URL))

define Build/Prepare/luci-app-fwupdate
	$(INSTALL_DIR) $(PKG_BUILD_DIR)/root/usr/share/fwupdate
	@[ -z "$(FWUPDATE_SUPPORT)" ] || printf '%s' "$(FWUPDATE_SUPPORT)" | grep -Eq '^https://[^[:space:]]+$$$$' || { \
		echo "luci-app-fwupdate: FWUPDATE_SUPPORT_URL (CONFIG_FWUPDATE_SUPPORT_URL) must be empty or an https:// URL." >&2; exit 1; }
	printf '{"support":"%s"}\n' "$(FWUPDATE_SUPPORT)" > $(PKG_BUILD_DIR)/root/usr/share/fwupdate/build.json
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
