defmodule CourtsideWeb.DeviceController do
  use CourtsideWeb, :controller

  @doc """
  The device the token belongs to (CourtsideWeb.Plugs.DeviceAuth). A phone calls this
  once, when it's given a token, to learn its organization.
  """
  def show(%{assigns: %{device: device}} = conn, _params) do
    json(conn, %{id: device.id, name: device.name, organization_id: device.organization_id})
  end
end
