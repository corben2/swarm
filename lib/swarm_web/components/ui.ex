defmodule SwarmWeb.UI do
  @moduledoc "Small components and helpers shared by Swarm's pages."

  use Phoenix.Component

  attr :status, :string, required: true

  def status_badge(assigns) do
    ~H"""
    <span class={["badge badge-sm", status_class(@status)]}>{String.replace(@status, "_", " ")}</span>
    """
  end

  defp status_class("running"), do: "badge-info"
  defp status_class("waiting"), do: "badge-success"
  defp status_class("finished"), do: "badge-neutral"
  defp status_class("cancelled"), do: "badge-warning"
  defp status_class("over_budget"), do: "badge-warning"
  defp status_class("failed"), do: "badge-error"
  defp status_class(_), do: "badge-ghost"

  @doc """
  A group of checkboxes for a list field. Sends `""` too, so unchecking
  everything clears the list.
  """
  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :options, :list, required: true, doc: "names, or {label, value} pairs"
  attr :hint, :string, default: nil

  def checkgroup(assigns) do
    assigns = assign(assigns, :selected, List.wrap(assigns.field.value))

    ~H"""
    <fieldset class="fieldset">
      <legend class="fieldset-legend">{@label}</legend>
      <input type="hidden" name={@field.name <> "[]"} value="" />
      <p :if={@options == []} class="text-sm opacity-60">None available yet.</p>
      <div class="flex flex-wrap gap-x-5 gap-y-2">
        <label :for={option <- @options} class="label cursor-pointer gap-2">
          <input
            type="checkbox"
            name={@field.name <> "[]"}
            value={option_value(option)}
            checked={option_value(option) in @selected}
            class="checkbox checkbox-sm"
          />
          <span>{option_label(option)}</span>
        </label>
      </div>
      <p :if={@hint} class="label text-xs">{@hint}</p>
      <p
        :for={msg <- Enum.map(@field.errors, &SwarmWeb.CoreComponents.translate_error/1)}
        class="text-error text-sm"
      >
        {msg}
      </p>
    </fieldset>
    """
  end

  defp option_value({_label, value}), do: value
  defp option_value(value), do: value
  defp option_label({label, _value}), do: label
  defp option_label(value), do: value

  @doc "A short relative time, like \"3m ago\"."
  def ago(nil), do: ""

  def ago(%DateTime{} = time) do
    seconds = DateTime.diff(DateTime.utc_now(), time)

    cond do
      seconds < 60 -> "just now"
      seconds < 3600 -> "#{div(seconds, 60)}m ago"
      seconds < 86_400 -> "#{div(seconds, 3600)}h ago"
      true -> "#{div(seconds, 86_400)}d ago"
    end
  end

  def truncate(nil, _n), do: ""
  def truncate(text, n) when byte_size(text) <= n, do: text
  def truncate(text, n), do: String.slice(text, 0, n) <> "…"

  def number(n) when is_integer(n) and n >= 1_000_000, do: "#{Float.round(n / 1_000_000, 1)}M"
  def number(n) when is_integer(n) and n >= 1_000, do: "#{Float.round(n / 1_000, 1)}k"
  def number(n), do: to_string(n)
end
