Rails.application.routes.draw do
  # Swagger UI
  if Rails.env.development? || Rails.env.test?
    mount Rswag::Ui::Engine => "/api-docs"
    mount Rswag::Api::Engine => "/api-docs"
  end

  namespace :api do
    namespace :v1 do
      # Auth
      post   "signup",  to: "registrations#create"
      post   "login",   to: "sessions#create"
      post   "refresh", to: "sessions#refresh"
      delete "logout",  to: "sessions#destroy"
      get    "me",      to: "users#me"

      resource :session, only: [:create, :destroy]
      resources :passwords, param: :token

      # Cart
      resource :cart, only: [:show] do
        collection do
          post   "add",    to: "carts#add_item"
          get    "",       to: "carts#show"
          put    "update", to: "carts#update_item"
          delete "remove", to: "carts#remove_item"
        end

        post   :add_item
        patch  "items/:id", action: :update_item
        delete "items/:id", action: :remove_item
      end

      # Orders
      resources :orders, only: [:index, :show, :create, :update] do
        member do
          patch :cancel
        end
      end

      # Payments
      post "payments/create_order", to: "payments#create_order"
      post "payments/verify", to: "payments#verify"
      post "payments/webhook", to: "payments#webhook"
      post "payments/refund", to: "payments#refund"

      # Catalog
      resources :categories

      resources :products do
        resources :variants, controller: "product_variants"
      end

      resources :users

      get "dashboard", to: "dashboard#index"
      get "health",    to: "health#show"
    end
  end

  # Health check
  get "up" => "rails/health#show", as: :rails_health_check
end