/// The names Windows keeps for devices, in lower case.
final Set<String> _deviceNames = {
  'con', 'prn', 'aux', 'nul', //
  for (final port in ['com', 'lpt'])
    for (final digit in '123456789¹²³'.split('')) '$port$digit',
};

/// Whether Windows reads [name] as a device, such as `CON`, `nul` or `com1.txt`, and so refuses it for a file or folder.
bool isWindowsDeviceName(String name) => _deviceNames.contains(name.split('.').first.trim().toLowerCase());
