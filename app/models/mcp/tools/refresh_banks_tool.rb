module Mcp
  module Tools
    # Ask the banks now: one early refresh per two-hour round.
    class RefreshBanksTool < MCP::Tool
      tool_name "refresh_banks"
      title "Refresh from the banks"
      description "Read the banks now instead of waiting for the next automatic refresh " \
                  "(every two hours). Each round allows one early refresh; new transactions " \
                  "land in the tray in a minute or so."
      input_schema(properties: {}, required: [])
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      class << self
        def call(server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            ctx.require_change!
            refresh = ctx.budget.refresh
            if refresh.running?
              ctx.ok("Already refreshing. Check back in a minute.", running: true)
            elsif ctx.budget.bank_connections.none?
              raise Mcp::Refused, "No bank is connected yet. Someone on the budget connects one on the Banks page."
            elsif !refresh.early_available?
              raise Mcp::Refused, "This round's early refresh is used. The next one is automatic."
            else
              BankRefreshJob.perform_later(ctx.budget.id, early: true)
              ctx.ok("Refreshing from the bank. New transactions land in the tray in a minute or so.", running: true)
            end
          end
        end
      end
    end
  end
end
