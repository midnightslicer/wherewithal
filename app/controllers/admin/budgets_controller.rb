module Admin
  # Every budget on the server and who's on it. Never their money: no
  # amounts, accounts or transactions are shown here (the one rule).
  class BudgetsController < BaseController
    before_action :set_budget, only: [ :edit, :update, :destroy ]

    def index
      @budgets = Budget.left_joins(:budget_memberships)
                             .select("budgets.*, COUNT(budget_memberships.id) AS members_count")
                             .group("budgets.id").order(:name)
      @budget = Budget.new
    end

    def create
      @budget = Budget.new(budget_params.merge(started_by: current_user))
      if @budget.save
        @budget.budget_memberships.create!(user: current_user)
        redirect_to admin_root_path, notice: "Created #{@budget.name}. You're on it, so it's in your budget switcher."
      else
        @budgets = Budget.order(:name)
        render :index, status: :unprocessable_content
      end
    end

    def edit
      @members = @budget.budget_memberships.eager_load(:user).order("users.first_name", "users.last_name")
    end

    def update
      if @budget.update(budget_params)
        redirect_to admin_root_path, notice: "Saved #{@budget.name}."
      else
        @members = @budget.budget_memberships.eager_load(:user).order("users.first_name", "users.last_name")
        render :edit, status: :unprocessable_content
      end
    end

    def destroy
      @budget.destroy
      redirect_to admin_root_path, notice: "Deleted #{@budget.name} and everything in it.", status: :see_other
    end

    private

    def set_budget
      @budget = Budget.find(params[:id])
    end

    def budget_params
      params.require(:budget).permit(:name, :time_zone)
    end
  end
end
