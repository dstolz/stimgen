function h = sha256_hex_(x)
% h = sha256_hex_(x)
% SHA-256 of the bytes of a double array, as a lower-case hex string. Used to
% identify the filter taps a stream ran with, in the record.
bytes = typecast(double(x(:)), 'uint8');
md = java.security.MessageDigest.getInstance('SHA-256');
md.update(typecast(bytes, 'int8'));
d = typecast(int8(md.digest()), 'uint8');
h = string(lower(reshape(dec2hex(d, 2).', 1, [])));
end
