function ensure_host_connected_(obj)
% ensure_host_connected_() - Connect a loaded-but-idle host.
% The same steps a Run performs: connect the interfaces and put
% them in Preview mode. No-op without a protocol or when
% already connected.
% "NotConnected" (interfaces present, none connected) needs connecting as
% much as "None" does; only "None" was acted on, so a preview against such a
% host never connected it.
if obj.Host.hasProtocol() && any(obj.Host.connectionState() == ["None", "NotConnected"])
    obj.Host.connect();
    obj.Host.setMode("Preview");
    obj.update_protocol_status_;
end
end
