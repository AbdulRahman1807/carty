Rails.application.routes.draw do
  # Swagger UI
  if Rails.env.local?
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
      delete "me",      to: "accounts#destroy"

      # Account Management
      # Deleting the account is DELETE /me (above).
      resource :account, only: [:show] do
        patch :password, action: :change_password
        put   :password, action: :change_password
      end

      # Address Book
      resources :addresses do
        member do
          patch :set_default
        end
      end

      # Wishlist
      get    "wishlist",             to: "wishlist#index"
      put    "wishlist/:product_id", to: "wishlist#add"
      delete "wishlist/:product_id", to: "wishlist#remove"

      # The store's About and FAQ pages
      get "store_pages", to: "store_pages#index"

      # "Tell me when it's back" for sold-out sizes
      resources :stock_alerts, only: [:index, :create, :destroy]

      # Address Metadata & International Standards
      resources :address_metadata, only: [:index, :show] do
        collection do
          get :cities
          get :pin_check
          get :pin_lookup
          get :delivery_estimate
          get :autocomplete
          post :validate
        end
      end

      # Email Verification
      post "email_verification/verify", to: "email_verifications#verify"
      post "email_verification/resend", to: "email_verifications#resend"
      get  "email_verification/status", to: "email_verifications#status"

      resource :session, only: [:create, :destroy]
      resources :passwords, param: :token, only: [:create, :update]
      resources :team_invitations, param: :token, only: [:show, :update]

      # Cart
      resource :cart, only: [:show] do
        collection do
          post   "add",    to: "carts#add_item"
          get    "",       to: "carts#show"
          put    "update", to: "carts#update_item"
          delete "remove", to: "carts#remove_item"
          post   "merge",  to: "carts#merge"
          post   "reorder", to: "carts#reorder"
          post   "acknowledge_prices", to: "carts#acknowledge_prices"
          post   "summary", to: "carts#summary"
        end

        post   :add_item
        patch  "items/:id", action: :update_item
        delete "items/:id", action: :remove_item
      end

      # Orders
      resources :orders, only: [:index, :show, :create, :update] do
        member do
          patch :cancel
          patch :processing
          patch :ship
          patch :deliver
          patch :return_to_origin
          get   :timeline
          get   :invoice
          get   "credit_notes/:credit_note_id", action: :credit_note, as: :credit_note
          get   :fulfillment_events
          post  :return_request
        end
        collection do
          post :preview
          post :lookup
        end
      end

      # Order Returns
      resources :order_returns, only: [:index, :show, :create] do
        member do
          patch :approve
          patch :reject
          patch :receive
        end
      end

      # Coupons

      # Payments
      post "payments/create_order", to: "payments#create_order"
      post "payments/verify", to: "payments#verify"
      post "payments/webhook", to: "payments#webhook"
      post "payments/refund", to: "payments#refund"

      # Catalog
      resources :categories do
        # The order a parent's categories show in: { parent_id, ids } with every one of them.
        collection do
          put :reorder
        end
      end

      # AI Shopping Assistant
      post "chat", to: "chat#create"

      # Reviewing what an order delivered, from the review request email's link (no sign-in).
      get    "order_reviews/:token", to: "order_reviews#show"
      post   "order_reviews/:token/reviews", to: "order_reviews#create"
      patch  "order_reviews/:token/reviews/:id", to: "order_reviews#update"
      delete "order_reviews/:token/reviews/:id", to: "order_reviews#destroy"

      resources :products do
        collection do
          get :autocomplete
          get :facets
        end
        member do
          get :related
        end
        resources :variants, controller: "product_variants"
        resources :reviews, only: [:index, :create, :update, :destroy] do
          collection do
            get :my_review
            get :eligibility
          end
          member do
            post :report
          end
        end
      end

      # Reviews Admin
      resources :reviews, only: [:index] do
        member do
          patch :moderate
          patch :reply
        end
      end

      # Customer accounts. The store team is managed under admin/team_members.
      resources :users, except: [:create]

      # Storefront Configuration
      get "storefront/home", to: "storefront_home#show"
      resources :collections, only: [:index, :show], param: :slug
      get   "storefront/config", to: "storefronts#show"
      get   "admin/storefront/config", to: "storefronts#admin_show"
      patch "admin/storefront/config", to: "storefronts#update"
      put   "admin/storefront/config", to: "storefronts#update"
      post  "admin/storefront/publish", to: "storefronts#publish"
      post  "admin/storefront/unpublish", to: "storefronts#unpublish"
      put    "admin/storefront/:asset", to: "storefronts#attach_branding", constraints: { asset: /logo|favicon/ }
      delete "admin/storefront/:asset", to: "storefronts#remove_branding", constraints: { asset: /logo|favicon/ }

      # Admin Refunds & Reconciliation
      namespace :admin do
        resources :team_members, only: [:index, :create, :update, :destroy] do
          member do
            post :resend_invitation
          end
        end
        resources :activity_events, only: [:index]
        resources :collections, only: [:index, :show, :create, :update, :destroy] do
          collection do
            post :preview
          end
        end
        resources :banners, only: [:index, :create, :update, :destroy] do
          collection do
            put :reorder
          end
        end
        resources :announcements, only: [:index, :create, :update, :destroy]
        resource :homepage, only: [:show, :update], controller: "homepage"
        resource :store_pages, only: [:show, :update]
        resources :payment_reviews, only: [:index]
        resources :reconciliation_anomalies, only: [:index] do
          member { post :resolve }
        end
        resources :orders, only: [:create]
        resources :couriers, only: [:index]
        resources :coupons, only: [:index, :create, :update, :destroy]
        resource :product_export, only: [:show]
        resource :product_import, only: [:create]
        resources :customers, only: [] do
          resources :addresses, only: [:index], controller: "customer_addresses"
        end
        resource :payment_status, only: [:show], controller: "payment_status"
        resource :launch_checklist, only: [:show], controller: "launch_checklist"
        resources :refunds, only: [:index] do
          member do
            post :reconcile
            post :mark_failed
          end
        end
      end

      get "dashboard", to: "dashboard#index"
      get "health",    to: "health#show"
    end
  end

  # For search engines (nginx forwards these two paths to the API)
  get "sitemap.xml", to: "seo#sitemap", as: :sitemap, defaults: { format: :xml }
  get "robots.txt", to: "seo#robots", as: :robots, defaults: { format: :text }

  # Health check
  get "up" => "rails/health#show", as: :rails_health_check
end
