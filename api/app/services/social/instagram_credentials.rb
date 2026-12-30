# The account of Instagram that the owner connected. Refer to MetaCredentials.
class InstagramCredentials
  include MetaCredentials

  # The Redis hash. "access_token" is encrypted, and the other fields are plain text.
  REDIS_KEY = "instagram:credentials".freeze
  # ⚠️ Never change this value. Refer to EncryptedCredentials.
  ENCRYPTION_SALT = "instagram credentials".freeze
end
