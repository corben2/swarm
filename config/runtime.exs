import Config

# Any ReqLLM provider:model string works, e.g. "anthropic:<model>". ReqLLM
# reads API keys (ANTHROPIC_API_KEY, OPENAI_API_KEY, ...) from the
# environment on its own.
if model = System.get_env("SWARM_MODEL") do
  config :sluice_ai, model: model
end
