require 'digest'

module CacheKeys
  extend ActiveSupport::Concern

  include CacheKeysHelper
  include Events::Types

  CACHE_KEYS_EXPIRY = 72.hours

  included do
    class_attribute :cacheable_models
    self.cacheable_models = [Label, Inbox, Team, CannedResponse]
  end

  def cache_keys
    keys = {}
    self.class.cacheable_models.each do |model|
      cache_key = fetch_value_for_key(id, model.name.underscore)
      # Tie the inbox cache to the API source files, not only to Inbox rows.
      # Without this a serializer/model deploy can leave browsers serving stale
      # IndexedDB inbox payloads that are missing newly added fields.
      cache_key = "#{cache_key}-#{inbox_code_version}" if model == Inbox && is_a?(Account)
      keys[model.name.underscore.to_sym] = cache_key
    end

    keys
  end

  def update_cache_key(key)
    update_cache_key_for_account(id, key)
    dispatch_cache_update_event
  end

  def reset_cache_keys
    self.class.cacheable_models.each do |model|
      update_cache_key_for_account(id, model.name.underscore)
    end

    ::Conversations::UnreadCounts::Store.clear_account!(id)
    dispatch_cache_update_event
  end

  private

  def inbox_code_version
    @inbox_code_version ||= Digest::SHA256.hexdigest(
      inbox_cache_files.map do |path|
        path.file? ? "#{path}:#{Digest::SHA256.file(path).hexdigest}" : "#{path}:missing"
      end.join('|')
    ).first(12)
  end

  def inbox_cache_files
    %w[
      app/models/inbox.rb
      app/models/whatsapp_connection.rb
      app/views/api/v1/models/_inbox.json.jbuilder
      app/controllers/api/v1/accounts/inboxes_controller.rb
    ].map { |path| Rails.root.join(path) }
  end

  def update_cache_key_for_account(account_id, key)
    prefixed_cache_key = get_prefixed_cache_key(account_id, key)
    Redis::Alfred.setex(prefixed_cache_key, Time.now.utc.to_i, CACHE_KEYS_EXPIRY)
  end

  def dispatch_cache_update_event
    Rails.configuration.dispatcher.dispatch(ACCOUNT_CACHE_INVALIDATED, Time.zone.now, cache_keys: cache_keys, account: self)
  end
end
