Rails.application.routes.draw do
  # Health check for kamal-proxy and uptime monitors: 200 if the app boots.
  get "up" => "rails/health#show", as: :rails_health_check

  # Installable app: manifest and service worker (PwaController, no sign-in).
  get "manifest.webmanifest", to: "pwa#manifest",       as: :pwa_manifest,       format: false
  get "service-worker.js",    to: "pwa#service_worker", as: :pwa_service_worker, format: false

  # Sign-in (password, passkey, email link, two-step), first-run setup,
  # invitation links and the account's security actions: Hearth Auth.
  # SetupController and InvitationsController add the budget to them.
  hearth_auth_routes controllers: { setup: "setup", invitations: "invitations" }
  post "setup/restore", to: "setup#restore", as: :setup_restore

  # The month: what's planned, what's spent, and the tray of transactions
  # to sort (dragged onto a category: FilingsController).
  root to: "home#show"
  post   "transactions/:id/filing", to: "filings#create",  as: :transaction_filing
  delete "transactions/:id/filing", to: "filings#destroy"
  get "transactions/:transaction_id/splits/new", to: "splits#new", as: :new_transaction_split
  post "transactions/:transaction_id/splits", to: "splits#create", as: :transaction_splits
  get "transactions/:transaction_id/splits/edit", to: "splits#edit", as: :edit_transaction_split
  patch "transactions/:transaction_id/splits", to: "splits#update"
  post "transactions/:id/mixed_payee", to: "mixed_payees#create", as: :transaction_mixed_payee
  # Who is paying back part of a charge (Payback): added from the charge's
  # page, changed on a page of its own.
  post "transactions/:transaction_id/paybacks", to: "paybacks#create", as: :transaction_paybacks
  get "transactions/:transaction_id/paybacks/:id/edit", to: "paybacks#edit", as: :edit_transaction_payback
  patch "transactions/:transaction_id/paybacks/:id", to: "paybacks#update", as: :transaction_payback
  delete "transactions/:transaction_id/paybacks/:id", to: "paybacks#destroy"
  delete "mixed_payees/:id", to: "mixed_payees#destroy", as: :mixed_payee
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
  # Undoing changes to it: one, or all a month has of its own.
  delete "plan/changes", to: "plan_changes#clear", as: :plan_changes
  resources :plan_changes, only: :destroy, path: "plan/changes"
  resources :categories, except: [ :index, :show ] do
    patch :order, on: :collection
  end
  resources :income_sources, except: [ :index, :show ], path: "income"
  # One month's income set by hand: /income-for/2026-12/edit.
  resources :month_incomes, only: [ :edit, :update, :destroy ], param: :month, path: "income-for",
                            constraints: { month: /\d{4}-\d{2}/ }

  # Mercury's connections (tokens), other banks' (Plaid), their accounts, and refreshing them.
  get "banks", to: "mercury_connections#index", as: :bank_accounts
  resources :mercury_connections, only: [ :create, :update, :destroy ], path: "banks/connections"
  # Before banks/plaid/:id. Plaid's dashboard lists this address, so it stays put.
  get "banks/plaid/return", to: "plaid_connections#resume", as: :plaid_return
  resources :plaid_connections, only: [ :new, :create, :edit, :update, :destroy ], path: "banks/plaid"
  resources :bank_account_settings, only: :update, path: "banks/accounts", controller: "bank_accounts"
  post "banks/refresh", to: "refreshes#create", as: :bank_refresh

  # The budget itself: name, clock, who's on it, inviting someone onto it;
  # starting another one; switching.
  resource :budget, only: [ :show, :update, :new, :create ]
  get "budget/none", to: "budgets#none", as: :no_budget
  post "switch_budget", to: "budgets#switch", as: :switch_budget
  resources :budget_invitations, only: [ :new, :create, :show, :destroy ], path: "budget/invitations"
  resources :budget_members, only: :destroy, path: "budget/members"

  # Bring your own agent: keys for the API (each reaches one budget as one
  # person on it), and the skill that teaches an agent to use it.
  resources :api_keys, only: [ :create, :destroy ], path: "agents/keys"
  get "agents", to: "agents#show", as: :agents
  get "agents/skill", to: "agents#skill", as: :agent_skill

  # The same, as an MCP server (McpController): one endpoint, same keys,
  # for clients that speak MCP (Gemini, Claude…). No sign-in, no CSRF.
  match "mcp", to: "mcp#show", via: [ :get, :post, :delete ], as: :mcp

  # The API an agent uses (Api::V1, a key in the Authorization header).
  # JSON in, JSON out; the skill's reference (app/views/agents/skill)
  # describes every route here.
  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      root to: "budgets#show"
      # The skill that explains all of this, for an agent to install or update itself.
      get "skill", to: "skills#show", as: :skill
      get "months/:month", to: "months#show", as: :month, constraints: { month: /\d{4}-\d{2}|current/ }
      put "months/:month/income", to: "months#set_income", as: :month_income, constraints: { month: /\d{4}-\d{2}|current/ }
      delete "months/:month/income", to: "months#clear_income", constraints: { month: /\d{4}-\d{2}|current/ }
      delete "months/:month/changes", to: "months#clear_changes", as: :month_changes, constraints: { month: /\d{4}-\d{2}|current/ }
      resources :plan_changes, only: :destroy
      resources :transactions, only: [ :index, :show, :create, :update, :destroy ] do
        resource :filing, only: [ :update, :destroy ]
        resource :splits, only: :update
      end
      # Many filings at once (sorting a whole tray): all or nothing.
      post "filings", to: "filings#batch", as: :filings
      resources :categories, only: [ :index, :show, :create, :update, :destroy ] do
        put :order, on: :collection
      end
      resources :income_sources, only: [ :index, :show, :create, :update, :destroy ], path: "income"
      resources :rules, only: [ :index, :destroy ]
      resources :mixed_payees, only: [ :create, :destroy ]
      resources :accounts, only: [ :index, :update ]
      post "refresh", to: "refreshes#create", as: :refresh
      # Anything else under /api: a JSON 404, not the HTML page.
      match "*path", to: "budgets#missing", via: :all
    end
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

  # A person's photo, by its signed id, for the browser to keep (PhotosController).
  get "photos/:id", to: "photos#show", as: :photo

  # Everyone's own account: profile and notifications. Email, password,
  # passkeys and two-step verification come from hearth_auth_routes.
  namespace :account do
    root to: "profiles#show"
    resource :profile, only: :update
    # "What's new" closed: don't show it again until the next version.
    resource :changelog, only: [] do
      post :seen
    end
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
