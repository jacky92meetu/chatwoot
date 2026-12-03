# == Schema Information
#
# Table name: whatsapp_connections
#
#  id               :bigint           not null, primary key
#  inbox_identifier :string
#  inbox_name       :string
#  metadata         :jsonb            not null
#  phone_number     :string
#  status           :string           default("created"), not null
#  created_at       :datetime         not null
#  updated_at       :datetime         not null
#  account_id       :bigint           not null
#  external_id      :string           not null
#  inbox_id         :bigint
#
# Indexes
#
#  index_whatsapp_connections_on_account_id   (account_id)
#  index_whatsapp_connections_on_external_id  (external_id) UNIQUE
#  index_whatsapp_connections_on_inbox_id     (inbox_id) UNIQUE
#
class WhatsappConnection < ApplicationRecord
  belongs_to :account
  belongs_to :inbox, optional: true

  has_many :whatsapp_connection_events, dependent: :nullify

  validates :external_id, presence: true, uniqueness: true
  validates :inbox_id, uniqueness: true, allow_nil: true
  validates :status, presence: true

  before_destroy :capture_status_before_destroy

  after_create_commit :record_created_event
  after_update_commit :record_status_event, if: :saved_change_to_status?
  after_destroy_commit :record_destroyed_event
  # Register the health broadcast once for every commit; separate after_*_commit
  # registrations of the same method collapse into a single `on:` scope in Rails.
  after_commit :dispatch_health_update

  def self.health_state(status)
    case status
    when 'open', 'connected' then 'connected'
    when 'connecting' then 'connecting'
    when 'close', 'closed', 'disconnected' then 'disconnected'
    else 'unknown'
    end
  end

  private

  def record_created_event
    record_event('created')
  end

  def record_status_event
    record_event('status_changed')
  end

  def record_destroyed_event
    record_event('destroyed')
  end

  def record_event(event)
    return if inbox_id.blank? || account_id.blank?

    WhatsappConnectionEvent.create!(
      account_id: account_id,
      inbox_id: inbox_id,
      whatsapp_connection_id: id,
      event: event,
      status: status
    )
  rescue ActiveRecord::RecordInvalid, ActiveRecord::StatementInvalid => e
    Rails.logger.warn("[WhatsApp connection] history event failed: #{e.class}: #{e.message}")
  end

  def capture_status_before_destroy
    @status_before_destroy = status
  end

  def dispatch_health_update
    inbox = Inbox.find_by(id: inbox_id)
    return unless inbox

    inbox.update_account_cache
    health = inbox.whatsapp_health
    Whatsapp::ConnectionAlertsJob.perform_later(inbox.id) if health_changed?

    Rails.configuration.dispatcher.dispatch(
      WHATSAPP_CONNECTION_UPDATED,
      Time.zone.now,
      account_id: account_id,
      inbox_id: inbox_id,
      whatsapp_health: health,
      notify: health_alert?(health)
    )
  rescue StandardError => e
    Rails.logger.warn("[WhatsApp connection] health broadcast failed: #{e.class}: #{e.message}")
  end

  # Only notify when the connection transitions into an attention state, so a
  # flapping provider does not raise a toast on every status write.
  def health_alert?(health)
    previous_state = previous_health_state
    health[:needs_attention] && previous_state.present? && !attention_state?(previous_state)
  end

  def previous_health_state
    previous_status = if defined?(@status_before_destroy)
                        @status_before_destroy
                      elsif saved_change_to_status?
                        saved_change_to_status.first
                      end
    return if previous_status.blank?

    self.class.health_state(previous_status)
  end

  def health_changed?
    saved_change_to_status? || defined?(@status_before_destroy)
  end

  def attention_state?(state)
    %w[connecting disconnected unknown].include?(state)
  end
end
