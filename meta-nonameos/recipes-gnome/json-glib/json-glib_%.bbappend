# The developer kit (meta-toolchain-qt6) pulls json-glib in. Its introspection data (.gir) step fails here on a
# warning set as fatal; nothing we build needs that data, so skip it.
GI_DATA_ENABLED = "False"
