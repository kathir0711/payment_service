class ApplicationController < ActionController::API
  before_action :set_request_id

  private

  # Attach a unique request ID for tracing logs across the request lifecycle
  def set_request_id
    request.request_id = request.headers["X-Request-Id"] || SecureRandom.uuid
    Rails.logger.tagged(request.request_id) { }
  end

  # ── Common Response Helpers ──

  def render_success(data = nil, status: :ok, **kwargs)
    body = data || kwargs
    render json: body, status: status
  end

  def render_error(error, message: nil, status: :bad_request, **extras)
    body           = { error: error }
    body[:message] = message if message
    body.merge!(extras)
    render json: body, status: status
  end

  def render_not_found(resource = "Resource")
    render_error("#{resource} not found", status: :not_found)
  end

  def render_conflict(error, message: nil, **extras)
    render_error(error, message: message, status: :conflict, **extras)
  end

  def render_validation_errors(record)
    render_error("Validation failed", details: record.errors.full_messages, status: :bad_request)
  end
end
