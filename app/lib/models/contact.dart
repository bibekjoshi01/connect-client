import 'cidn.dart';

/// A person saved on this device, identified by their CIDN.
class Contact {
  Contact({
    required this.cidn,
    required this.name,
    this.favorite = false,
    this.blocked = false,
  }) : assert(isValidCidn(cidn), 'Contact CIDN must be 10 digits');

  final String cidn;
  String name;
  bool favorite;
  bool blocked;
}
