import Config

if config_env() == :test do
  # Tests script the model instead of calling one.
  config :sluice_ai, llm: Swarm.FakeLLM, model: "fake:model"
end
