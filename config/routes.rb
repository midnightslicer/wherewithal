Rails.application.routes.draw do
  # Health check for kamal-proxy and uptime monitors: 200 if the app boots.
  get "up" => "rails/health#show", as: :rails_health_check

  # Installable app: manifest and service worker (PwaController, no sign-in).
  get "manifest.webmanifest", to: "pwa#manifest",       as: :pwa_manifest,       format: false
  get "service-worker.js",    to: "pwa#service_worker", as: :pwa_service_worker, format: false

  # First-run setup (also the target of the first-run gate)
  get  "setup",                 to: "setup#show",            as: :setup
  post "setup",                 to: "setup#create"
  post "setup/unlock",          to: "setup#unlock",          as: :setup_unlock
  post "setup/passkey_options", to: "setup#passkey_options", as: :setup_passkey_options
  post "setup/restore",         to: "setup#restore",         as: :setup_restore

  # Sign-in: Devise password flow (no public sign-up), then an optional
  # authenticator-code step; or a passkey.
  devise_for :users, skip: :registrations,
                     controllers: { sessions: "users/sessions", passwords: "users/passwords" }
  get  "users/two_factor",        to: "users/two_factor#show",            as: :user_two_factor
  post "users/two_factor",        to: "users/two_factor#create"
  post "users/passkey/options",   to: "users/passkey_sessions#options",   as: :user_passkey_options
  post "users/passkey",           to: "users/passkey_sessions#create",    as: :user_passkey_session

  # Public invitation join flow
  get  "invitations/:token",                 to: "invitations#show",            as: :invitation
  post "invitations/:token/join",            to: "invitations#join",            as: :join_invitation
  post "invitations/:token/accept",          to: "invitations#accept",          as: :accept_invitation
  post "invitations/:token/passkey_options", to: "invitations#passkey_options", as: :invitation_passkey_options

  # The month: what's planned, what's spent, and the tray of transactions
  # to sort (dragged onto a category: FilingsController).
  root to: "home#show"
  post   "transactions/:id/filing", to: "filings#create",  as: :transaction_filing
  delete "transactions/:id/filing", to: "filings#destroy"
  get "activity", to: "bank_transactions#index", as: :bank_transactions
  # The transactions as a CSV between two dates, and importing one back
  # (before activity/:id, which would take "spreadsheet" for an id).
  resource :spreadsheet, only: :show, path: "activity/spreadsheet" do
    get  :download
    post :preview
    post :import
  end
  get "activity/:id", to: "bank_transactions#show", as: :bank_transaction
  # Cash, typed in by hand.
  resources :cash_transactions, except: [ :index, :show ], path: "cash"
  resources :filing_rules, only: [ :index, :destroy ], path: "rules"

  # The plan: income first, then must-pays, then the rest around them.
  resource :plan, only: :show
  resources :categories, except: [ :index, :show ] do
    patch :order, on: :collection
  end
  resources :income_sources, except: [ :index, :show ], path: "income"
  # One month's income set by hand: /income-for/2026-12/edit.
  resources :month_incomes, only: [ :edit, :update, :destroy ], param: :month, path: "income-for",
                            constraints: { month: /\d{4}-\d{2}/ }

  # Mercury: connections (tokens), their accounts, and refreshing them.
  get "banks", to: "mercury_connections#index", as: :bank_accounts
  resources :mercury_connections, only: [ :create, :update, :destroy ], path: "banks/connections"
  resources :bank_account_settings, only: :update, path: "banks/accounts", controller: "bank_accounts"
  post "banks/refresh", to: "refreshes#create", as: :bank_refresh

  # The budget itself: name, clock, who's on it, inviting someone onto it,
  # the assistant's access; starting another one; switching.
  resource :budget, only: [ :show, :update, :new, :create ]
  get "budget/none", to: "budgets#none", as: :no_budget
  post "switch_budget", to: "budgets#switch", as: :switch_budget
  resources :budget_invitations, only: [ :new, :create, :show, :destroy ], path: "budget/invitations"
  resources :budget_members, only: :destroy, path: "budget/members"

  # The budget's assistant (an AI model its members chose): a conversation
  # that can read and change the budget, sorting the tray, and its settings.
  resource :assistant, only: [ :show, :update, :destroy ] do
    post :messages, to: "assistants#message"
    post :sort
    post :test
  end

  # Devices that get push notifications (always the signed-in person's own).
  resources :push_subscriptions, only: [ :create, :destroy ] do
    collection do
      post :test
      post :unsubscribe
      post :renew
    end
  end

  # "Unsubscribe from these emails": signed token, no sign-in (GET confirms, POST unsubscribes).
  get  "notifications/unsubscribe/:token", to: "notification_unsubscribes#show",   as: :notification_unsubscribe,
                                           constraints: { token: /[A-Za-z0-9_\-=]+/ }
  post "notifications/unsubscribe/:token", to: "notification_unsubscribes#create", constraints: { token: /[A-Za-z0-9_\-=]+/ }

  # Everyone's own account: profile, password, passkeys, two-step verification
  namespace :account do
    root to: "profiles#show"
    resource :profile, only: :update
    resource :password, only: :update
    resource :email, only: :update
    # "What's new" closed: don't show it again until the next version.
    resource :changelog, only: [] do
      post :seen
    end
    resources :passkeys, only: [ :create, :update, :destroy ] do
      post :options, on: :collection
    end
    resource :two_factor, only: [ :new, :create, :destroy ], controller: "two_factor"
    resource :recovery_codes, only: :create
    # How you hear about updates: devices, and push/email per kind of update.
    resource :notifications, only: [ :show, :update ] do
      post :pause
      post :resume
    end
  end

  # Admin namespace (admin check in Admin::BaseController)
  namespace :admin do
    root to: "budgets#index", as: :root
    resources :budgets, only: [ :index, :create, :edit, :update, :destroy ] do
      resources :memberships, only: :destroy
    end
    resources :invitations, only: [ :index, :new, :create, :show, :destroy ] do
      post :resend, on: :member
    end
    resources :users, only: [ :index, :update, :destroy ] do
      post :reset_security, on: :member
      post :password_link, on: :member
    end
    resource :settings, only: [ :show, :update ] do
      post :test_email, on: :collection
    end
    # The whole app as a zip (Backup); restoring is on a fresh server's setup page.
    resource :backup, only: [ :show, :create ]
    post "backup/restore", to: "backups#restore", as: :backup_restore
  end
end
