# The values of a settings form on top of their defaults, each one changed into a safe type. ShareCardSettings
# and CourseMapSettings use it, and each one sets @given and @defaults, and has #to_h.
module SafeSettings
  def [](key) = to_h.fetch(key)

  # The settings that the owner changed. The store keeps these only, thus a better default still gets
  # to the image.
  # @return [Hash]
  def changes
    to_h.reject { |key, value| value == @defaults[key] }
  end

  private

  def value(key) = @given.fetch(key, @defaults[key])

  # @param allowed [Enumerable] The values that are correct. A Hash has them as keys.
  def choice(key, allowed) = allowed.include?(value(key)) ? value(key) : @defaults[key]

  def number(key, range)
    number = Float(value(key), exception: false)
    number&.finite? ? number.clamp(range) : @defaults[key]
  end
end
