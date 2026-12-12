import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

const readingSourcesIndex =
    'https://raw.githubusercontent.com/unfo17/reading-sources/main/index.json';

bool _readingRepositoryFile(Uri uri) {
  final index = Uri.parse(readingSourcesIndex);
  return uri.origin == index.origin &&
      uri.pathSegments.length >= 4 &&
      uri.pathSegments.take(3).join('/') ==
          index.pathSegments.take(3).join('/') &&
      uri.pathSegments
          .skip(3)
          .every(
            (part) =>
                part.isNotEmpty &&
                part != '.' &&
                part != '..' &&
                !part.contains('/') &&
                !part.contains('\\'),
          );
}

Uri sourceHttps(String value, {Uri? relativeTo}) {
  final uri = relativeTo?.resolve(value) ?? Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      !uri.host.contains('.') ||
      uri.host.endsWith('.local') ||
      uri.host.endsWith('.localhost') ||
      InternetAddress.tryParse(uri.host) != null ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443 ||
      uri.hasFragment) {
    throw const FormatException('书源地址必须是公开的 HTTPS 地址');
  }
  return uri;
}

Uri sourceRelative(String value, Uri base) {
  final uri = sourceHttps(value, relativeTo: base);
  if (uri.origin != base.origin) {
    throw const FormatException('书源返回的地址超出了声明的站点');
  }
  return uri;
}

bool _publicAddress(InternetAddress address) {
  final octets = address.rawAddress;
  if (address.type == InternetAddressType.IPv6) {
    // Only global unicast. Exclude IPv4-mapped, NAT64, local and transition ranges.
    return (octets[0] & 0xe0) == 0x20 &&
        !(octets[0] == 0x20 && (octets[1] == 0x01 || octets[1] == 0x02));
  }
  final a = octets[0], b = octets[1];
  return a > 0 &&
      a < 224 &&
      a != 10 &&
      a != 127 &&
      !(a == 100 && b >= 64 && b <= 127) &&
      !(a == 169 && b == 254) &&
      !(a == 172 && b >= 16 && b <= 31) &&
      !(a == 192 && (b == 0 || b == 168)) &&
      !(a == 198 && (b == 18 || b == 19));
}

// VPN fake-IP DNS uses the benchmarking range. Keep TLS pinned to the
// requested hostname; never substitute a URL or relax certificate validation.
Future<InternetAddress> resolveSourceHost(Uri uri) async {
  final answers = await InternetAddress.lookup(
    uri.host,
  ).timeout(const Duration(seconds: 10));
  final public = answers.where(_publicAddress);
  if (public.isNotEmpty)
    return public.firstWhere(
      (a) => a.type == InternetAddressType.IPv4,
      orElse: () => public.first,
    );
  if (answers.isNotEmpty &&
      answers.every(
        (a) =>
            a.type == InternetAddressType.IPv4 &&
            a.rawAddress[0] == 198 &&
            (a.rawAddress[1] == 18 || a.rawAddress[1] == 19),
      ))
    return answers.first;
  throw const FormatException('书源地址未解析到公网');
}

Future<Uint8List> fetchSourceBytes(Uri url, int byteLimit) async {
  sourceHttps(url.toString());
  const timeout = Duration(seconds: 10);
  final client = HttpClient()..connectionTimeout = timeout;
  final readingRepository = _readingRepositoryFile(url);
  if (!readingRepository) {
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      if (uri.origin != url.origin || proxyHost != null) {
        throw const FormatException('书源请求超出了声明的站点');
      }
      final address = await resolveSourceHost(uri);
      final connection = await Socket.startConnect(address, uri.port);
      Socket? connected;
      final secure = connection.socket.then((socket) {
        connected = socket;
        return SecureSocket.secure(socket, host: uri.host);
      });
      return ConnectionTask.fromSocket(secure, () {
        if (connected case final socket?) {
          socket.destroy();
        } else {
          connection.cancel();
        }
      });
    };
  }
  try {
    return await (() async {
      var target = url;
      for (var redirect = 0; redirect <= 3; redirect++) {
        final request = await client.getUrl(target);
        request.followRedirects = false;
        request.headers.set(
          HttpHeaders.userAgentHeader,
          'Reading/SourceExtensions-1',
        );
        final response = await request.close();
        if (response.isRedirect) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null) throw const FormatException('书源重定向缺少地址');
          target = sourceRelative(location, target);
          if (readingRepository && !_readingRepositoryFile(target)) {
            throw const FormatException('仓库重定向超出了 Reading 书源目录');
          }
          await response.drain<void>();
          continue;
        }
        if (response.statusCode != HttpStatus.ok) {
          throw HttpException('书源返回 HTTP ${response.statusCode}');
        }
        final data = BytesBuilder(copy: false);
        await for (final chunk in response) {
          if (data.length + chunk.length > byteLimit) {
            throw const FormatException('书源响应超过大小限制');
          }
          data.add(chunk);
        }
        return data.takeBytes();
      }
      throw const FormatException('书源重定向次数过多');
    })().timeout(const Duration(seconds: 18));
  } finally {
    client.close(force: true);
  }
}
