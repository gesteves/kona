# Gives libvips the fonts of the share cards. The production image has no fonts of its own.
#
# ⚠️ fontconfig reads these variables at the first text that libvips draws, thus they must have a
# value before that.
ENV["FONTCONFIG_FILE"] = Rails.root.join("vendor/fonts/fonts.conf").to_s
# On macOS, Pango uses the system fonts and ignores fontconfig without this. Linux ignores it.
ENV["PANGOCAIRO_BACKEND"] = "fontconfig"
