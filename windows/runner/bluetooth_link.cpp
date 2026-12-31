// Carries the connection between two devices over Bluetooth.
//
// To the app it stays an ordinary connection. What another device sends over
// Bluetooth is passed on to the server the app runs on this computer, and to
// reach another device the app connects to a port here that leads there. So
// encryption and pairing are the same as over Wi-Fi, and nothing here looks at
// what goes through.
//
// Called from Dart through FFI.

#include <winsock2.h>
#include <ws2tcpip.h>
// After winsock2.
#include <ws2bth.h>
#include <windows.h>
#include <bluetoothapis.h>

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <thread>

namespace {

// The same in NearbyLinks.kt. It is how the two find each other among
// everything else a device offers.
// 5f3c9a52-7d0e-4c1b-9b1a-6d61726d656c
constexpr GUID kService = {
    0x5f3c9a52, 0x7d0e, 0x4c1b, {0x9b, 0x1a, 0x6d, 0x61, 0x72, 0x6d, 0x65, 0x6c}};

// Small, so that what the app has handed over is not far ahead of what the
// other device has got.
constexpr int kBuffer = 64 * 1024;

std::mutex mutex;
std::set<SOCKET> sockets;               // everything open, to end it all
SOCKET server = INVALID_SOCKET;         // where other devices come in
std::map<BTH_ADDR, uint16_t> gateways;  // the ports that lead to a device
uint32_t generation = 0;                // goes up when everything is ended

bool StartSockets() {
  static const bool ok = [] {
    WSADATA data;
    return WSAStartup(MAKEWORD(2, 2), &data) == 0;
  }();
  return ok;
}

// False when everything was ended meanwhile, and the socket with it.
bool Keep(SOCKET one, uint32_t of) {
  if (one == INVALID_SOCKET) return false;
  std::lock_guard<std::mutex> lock(mutex);
  if (of == generation) {
    sockets.insert(one);
    return true;
  }
  closesocket(one);
  return false;
}

// Closes a socket unless that was done already, by which time its number can
// belong to another one.
void Close(SOCKET one) {
  std::lock_guard<std::mutex> lock(mutex);
  if (sockets.erase(one) > 0) closesocket(one);
}

void Copy(SOCKET from, SOCKET to) {
  char buffer[16 * 1024];
  for (;;) {
    const int got = recv(from, buffer, sizeof(buffer), 0);
    if (got <= 0) break;
    for (int sent = 0; sent < got;) {
      const int some = send(to, buffer + sent, got - sent, 0);
      if (some <= 0) {
        shutdown(from, SD_BOTH);
        return;
      }
      sent += some;
    }
  }
  // What was sent still arrives, and then the other direction ends too.
  shutdown(to, SD_SEND);
  shutdown(from, SD_RECEIVE);
}

// Until either side hangs up. Closes both, a second later: what was sent last
// still arrives, and the other side is not relied on to hang up as well.
void Join(SOCKET one, SOCKET other) {
  std::mutex guard;
  std::condition_variable ended;
  int ends = 0;
  const auto copy = [&](SOCKET from, SOCKET to) {
    Copy(from, to);
    std::lock_guard<std::mutex> lock(guard);
    ends++;
    ended.notify_all();
  };
  std::thread there([&] { copy(one, other); });
  std::thread back([&] { copy(other, one); });
  {
    std::unique_lock<std::mutex> lock(guard);
    ended.wait(lock, [&] { return ends > 0; });
    ended.wait_for(lock, std::chrono::seconds(1), [&] { return ends > 1; });
  }
  Close(one);
  Close(other);
  there.join();
  back.join();
}

sockaddr_in Loopback(uint16_t port) {
  sockaddr_in address = {};
  address.sin_family = AF_INET;
  address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  address.sin_port = htons(port);
  return address;
}

// Takes other devices in, and leads them to the app's server.
void Serve(SOCKET listener, uint16_t port, uint32_t of) {
  for (;;) {
    const SOCKET device = accept(listener, nullptr, nullptr);
    if (device == INVALID_SOCKET) break;
    if (!Keep(device, of)) break;
    std::thread([=] {
      const SOCKET app = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
      const sockaddr_in address = Loopback(port);
      if (!Keep(app, of)) return Close(device);
      if (connect(app, reinterpret_cast<const sockaddr*>(&address),
                  sizeof(address)) != 0) {
        Close(app);
        Close(device);
        return;
      }
      Join(device, app);
    }).detach();
  }
  Close(listener);
}

// Leads what connects here to a device. One at a time: Bluetooth has only one
// such connection between two devices, and the next waits its turn.
void Lead(SOCKET listener, BTH_ADDR device, uint32_t of) {
  for (;;) {
    const SOCKET app = accept(listener, nullptr, nullptr);
    if (app == INVALID_SOCKET) break;
    if (!Keep(app, of)) break;
    const SOCKET there = socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
    if (!Keep(there, of)) {
      Close(app);
      continue;
    }
    SOCKADDR_BTH address = {};
    address.addressFamily = AF_BTH;
    address.btAddr = device;
    address.serviceClassId = kService;
    if (connect(there, reinterpret_cast<const sockaddr*>(&address),
                sizeof(address)) != 0) {
      Close(there);
      Close(app);
      continue;
    }
    Join(app, there);
  }
  Close(listener);
}

// Tells other devices which channel the service is on, or no longer.
bool Announce(SOCKADDR_BTH* address, bool on) {
  CSADDR_INFO info = {};
  info.LocalAddr.iSockaddrLength = sizeof(SOCKADDR_BTH);
  info.LocalAddr.lpSockaddr = reinterpret_cast<sockaddr*>(address);
  info.iSocketType = SOCK_STREAM;
  info.iProtocol = BTHPROTO_RFCOMM;
  wchar_t name[] = L"Marmelade";
  GUID service = kService;
  WSAQUERYSETW set = {};
  set.dwSize = sizeof(set);
  set.lpszServiceInstanceName = name;
  set.lpServiceClassId = &service;
  set.dwNameSpace = NS_BTH;
  set.dwNumberOfCsAddrs = 1;
  set.lpcsaBuffer = &info;
  return WSASetServiceW(&set, on ? RNRSERVICE_REGISTER : RNRSERVICE_DELETE, 0) ==
         0;
}

}  // namespace

#define MARMELADE_EXPORT extern "C" __declspec(dllexport)

// Whether there is Bluetooth, and it is on.
MARMELADE_EXPORT int32_t MarmeladeBluetoothReady() {
  BLUETOOTH_FIND_RADIO_PARAMS params = {sizeof(params)};
  HANDLE radio = nullptr;
  const HBLUETOOTH_RADIO_FIND found = BluetoothFindFirstRadio(&params, &radio);
  if (found == nullptr) return 0;
  CloseHandle(radio);
  BluetoothFindRadioClose(found);
  return 1;
}

// Writes a line for each paired computer or phone: its address, its kind
// and its name, in UTF-8 with tabs in between. Returns how many bytes there are, which can be more than fit.
MARMELADE_EXPORT int32_t MarmeladeBluetoothDevices(char* out, int32_t size) {
  std::string all;
  BLUETOOTH_DEVICE_SEARCH_PARAMS params = {};
  params.dwSize = sizeof(params);
  params.fReturnAuthenticated = TRUE;
  BLUETOOTH_DEVICE_INFO info = {};
  info.dwSize = sizeof(info);
  const HBLUETOOTH_DEVICE_FIND found = BluetoothFindFirstDevice(&params, &info);
  if (found != nullptr) {
    do {
      const ULONG major = GET_COD_MAJOR(info.ulClassofDevice);
      if (major != COD_MAJOR_COMPUTER && major != COD_MAJOR_PHONE) continue;
      char line[1024];
      const int length = std::snprintf(
          line, 32, "%012llX\t%s\t",
          static_cast<unsigned long long>(info.Address.ullLong),
          major == COD_MAJOR_PHONE ? "phone" : "computer");
      const int name =
          WideCharToMultiByte(CP_UTF8, 0, info.szName, -1, line + length,
                              static_cast<int>(sizeof(line)) - length, nullptr,
                              nullptr);
      all.append(line, length + (name > 0 ? name - 1 : 0));
      all.push_back('\n');
    } while (BluetoothFindNextDevice(found, &info));
    BluetoothFindDeviceClose(found);
  }
  const int32_t length = static_cast<int32_t>(all.size());
  if (length <= size) std::memcpy(out, all.data(), all.size());
  return length;
}

// Lets paired devices reach the app's server on [port]. Zero when it worked,
// and otherwise what Windows says went wrong.
MARMELADE_EXPORT int32_t MarmeladeBluetoothListen(int32_t port) {
  if (!StartSockets()) return WSASYSNOTREADY;
  uint32_t of;
  {
    std::lock_guard<std::mutex> lock(mutex);
    if (server != INVALID_SOCKET) return 0;
    of = generation;
  }
  const SOCKET listener = socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
  if (listener == INVALID_SOCKET) return WSAGetLastError();
  if (!Keep(listener, of)) return WSAEINTR;
  SOCKADDR_BTH address = {};
  address.addressFamily = AF_BTH;
  address.port = BT_PORT_ANY;
  int length = sizeof(address);
  if (bind(listener, reinterpret_cast<const sockaddr*>(&address), length) != 0 ||
      getsockname(listener, reinterpret_cast<sockaddr*>(&address), &length) != 0 ||
      listen(listener, 4) != 0 || !Announce(&address, true)) {
    const int error = WSAGetLastError();
    Close(listener);
    return error == 0 ? WSAEOPNOTSUPP : error;
  }
  {
    std::lock_guard<std::mutex> lock(mutex);
    if (of != generation) return WSAEINTR;
    server = listener;
  }
  std::thread(Serve, listener, static_cast<uint16_t>(port), of).detach();
  return 0;
}

// The port on this computer that leads to the device of that [address], or what
// Windows says went wrong, below zero. The device itself is only called once
// something connects to it.
MARMELADE_EXPORT int32_t MarmeladeBluetoothConnect(const char* text) {
  if (!StartSockets()) return -WSASYSNOTREADY;
  const BTH_ADDR device = std::strtoull(text, nullptr, 16);
  uint32_t of;
  {
    std::lock_guard<std::mutex> lock(mutex);
    const auto known = gateways.find(device);
    if (known != gateways.end()) return known->second;
    of = generation;
  }
  const SOCKET listener = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (listener == INVALID_SOCKET) return -WSAGetLastError();
  if (!Keep(listener, of)) return -WSAEINTR;
  // What is accepted has the same.
  setsockopt(listener, SOL_SOCKET, SO_RCVBUF,
             reinterpret_cast<const char*>(&kBuffer), sizeof(kBuffer));
  sockaddr_in address = Loopback(0);
  int length = sizeof(address);
  if (bind(listener, reinterpret_cast<const sockaddr*>(&address), length) != 0 ||
      getsockname(listener, reinterpret_cast<sockaddr*>(&address), &length) != 0 ||
      listen(listener, 8) != 0) {
    const int error = WSAGetLastError();
    Close(listener);
    return -error;
  }
  const uint16_t port = ntohs(address.sin_port);
  {
    std::lock_guard<std::mutex> lock(mutex);
    if (of != generation) return -WSAEINTR;
    gateways[device] = port;
  }
  std::thread(Lead, listener, device, of).detach();
  return port;
}

// Ends every connection, and is no longer there for other devices.
MARMELADE_EXPORT void MarmeladeBluetoothStop() {
  SOCKADDR_BTH address = {};
  int length = sizeof(address);
  std::lock_guard<std::mutex> lock(mutex);
  if (server != INVALID_SOCKET &&
      getsockname(server, reinterpret_cast<sockaddr*>(&address), &length) == 0) {
    Announce(&address, false);
  }
  server = INVALID_SOCKET;
  gateways.clear();
  generation++;
  for (const SOCKET one : sockets) closesocket(one);
  sockets.clear();
}
