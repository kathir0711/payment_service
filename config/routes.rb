require "sidekiq/web"

# Sidekiq Web needs sessions — API-only Rails doesn't include session middleware.
# Wrap it with cookie-based sessions so CSRF protection works.
Sidekiq::Web.use ActionDispatch::Cookies
Sidekiq::Web.use ActionDispatch::Session::CookieStore, key: "_payment_service_session"

Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :api do
    namespace :v1 do
      resources :payments, only: [ :create, :show ] do
        member do
          patch :cancel
        end
      end
    end
  end

  mount Sidekiq::Web => "/sidekiq"
end
