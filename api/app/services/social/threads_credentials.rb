# The account of Threads that the owner connected. Refer to MetaCredentials.
class ThreadsCredentials
  include MetaCredentials

  # The Redis hash. "access_token" is encrypted, and the other fields are plain text.
  REDIS_KEY = "threads:credentials".freeze
  # ⚠️ Never change this value. Refer to EncryptedCredentials.
  ENCRYPTION_SALT = "threads credentials".freeze
end
