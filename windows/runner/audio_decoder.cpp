// Turns a music file the audio engine cannot read, such as an m4a, into a WAV
// file that it can, with the decoders that come with Windows.
//
// Called from Dart through FFI, on a thread of its own.

#include <windows.h>

#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <wrl/client.h>

#include <cstdint>
#include <cstring>
#include <vector>

using Microsoft::WRL::ComPtr;

namespace {

#pragma pack(push, 1)
struct WavHeader {
  char riff[4] = {'R', 'I', 'F', 'F'};
  uint32_t riff_size = 0;
  char wave[8] = {'W', 'A', 'V', 'E', 'f', 'm', 't', ' '};
  uint32_t format_size = 16;
  uint16_t format = WAVE_FORMAT_PCM;
  uint16_t channels = 0;
  uint32_t rate = 0;
  uint32_t bytes_per_second = 0;
  uint16_t frame_size = 0;
  uint16_t bits = 0;
  char data[4] = {'d', 'a', 't', 'a'};
  uint32_t data_size = 0;
};
#pragma pack(pop)
static_assert(sizeof(WavHeader) == 44, "a WAV header has 44 bytes");

constexpr DWORD kAudio = static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM);

bool WriteAll(HANDLE file, const void* bytes, DWORD size) {
  DWORD written = 0;
  return WriteFile(file, bytes, size, &written, nullptr) && written == size;
}

HRESULT LastError() {
  const HRESULT result = HRESULT_FROM_WIN32(GetLastError());
  return FAILED(result) ? result : E_FAIL;
}

HRESULT Copy(IMFSourceReader* reader, HANDLE out) {
  // Sixteen bits, unless the file has more to give.
  ComPtr<IMFMediaType> native;
  HRESULT hr = reader->GetNativeMediaType(kAudio, 0, &native);
  if (FAILED(hr)) return hr;
  const UINT32 bits =
      MFGetAttributeUINT32(native.Get(), MF_MT_AUDIO_BITS_PER_SAMPLE, 16) > 16
          ? 24
          : 16;

  ComPtr<IMFMediaType> wanted;
  hr = MFCreateMediaType(&wanted);
  if (FAILED(hr)) return hr;
  wanted->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
  wanted->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
  wanted->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, bits);
  hr = reader->SetCurrentMediaType(kAudio, nullptr, wanted.Get());
  if (FAILED(hr) && bits != 16) {
    wanted->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
    hr = reader->SetCurrentMediaType(kAudio, nullptr, wanted.Get());
  }
  if (FAILED(hr)) return hr;

  WavHeader header;
  if (!WriteAll(out, &header, sizeof(header))) return LastError();

  // Samples come a few kilobytes at a time; the disk gets them by the megabyte.
  constexpr size_t kBuffer = 1 << 20;
  std::vector<BYTE> pending;
  pending.reserve(kBuffer * 2);
  uint64_t total = 0;
  for (;;) {
    DWORD flags = 0;
    ComPtr<IMFSample> sample;
    hr = reader->ReadSample(kAudio, 0, nullptr, &flags, nullptr, &sample);
    if (FAILED(hr)) return hr;
    if (sample) {
      ComPtr<IMFMediaBuffer> buffer;
      hr = sample->ConvertToContiguousBuffer(&buffer);
      if (FAILED(hr)) return hr;
      BYTE* bytes = nullptr;
      DWORD size = 0;
      hr = buffer->Lock(&bytes, nullptr, &size);
      if (FAILED(hr)) return hr;
      pending.insert(pending.end(), bytes, bytes + size);
      buffer->Unlock();
      if (pending.size() >= kBuffer) {
        if (!WriteAll(out, pending.data(), static_cast<DWORD>(pending.size()))) {
          return LastError();
        }
        pending.clear();
      }
      total += size;
      // The sizes in a WAV file have 32 bits.
      if (total > 0xFFFF0000ull) return HRESULT_FROM_WIN32(ERROR_FILE_TOO_LARGE);
    }
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
  }
  if (total == 0) return MF_E_INVALID_STREAM_DATA;
  if (!pending.empty() &&
      !WriteAll(out, pending.data(), static_cast<DWORD>(pending.size()))) {
    return LastError();
  }

  // Asked for only now: some kinds of AAC give their real rate once decoding
  // has begun.
  ComPtr<IMFMediaType> actual;
  hr = reader->GetCurrentMediaType(kAudio, &actual);
  if (FAILED(hr)) return hr;
  header.channels = static_cast<uint16_t>(
      MFGetAttributeUINT32(actual.Get(), MF_MT_AUDIO_NUM_CHANNELS, 2));
  header.rate =
      MFGetAttributeUINT32(actual.Get(), MF_MT_AUDIO_SAMPLES_PER_SECOND, 44100);
  header.bits = static_cast<uint16_t>(
      MFGetAttributeUINT32(actual.Get(), MF_MT_AUDIO_BITS_PER_SAMPLE, 16));
  header.frame_size = static_cast<uint16_t>(header.channels * header.bits / 8);
  header.bytes_per_second = header.rate * header.frame_size;
  header.data_size = static_cast<uint32_t>(total);
  header.riff_size = static_cast<uint32_t>(total + sizeof(header) - 8);
  if (SetFilePointer(out, 0, nullptr, FILE_BEGIN) == INVALID_SET_FILE_POINTER ||
      !WriteAll(out, &header, sizeof(header))) {
    return LastError();
  }
  return S_OK;
}

HRESULT Decode(const wchar_t* from, const wchar_t* to) {
  // Opened as a file rather than by address, which stops at 260 characters.
  ComPtr<IMFByteStream> stream;
  HRESULT hr = MFCreateFile(MF_ACCESSMODE_READ, MF_OPENMODE_FAIL_IF_NOT_EXIST,
                            MF_FILEFLAGS_NONE, from, &stream);
  if (FAILED(hr)) return hr;
  ComPtr<IMFSourceReader> reader;
  hr = MFCreateSourceReaderFromByteStream(stream.Get(), nullptr, &reader);
  if (FAILED(hr)) return hr;
  // Without the cover, which counts as a video.
  reader->SetStreamSelection(static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS),
                             FALSE);
  hr = reader->SetStreamSelection(kAudio, TRUE);
  if (FAILED(hr)) return hr;

  HANDLE out = CreateFileW(to, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                           FILE_ATTRIBUTE_TEMPORARY, nullptr);
  if (out == INVALID_HANDLE_VALUE) return LastError();
  hr = Copy(reader.Get(), out);
  CloseHandle(out);
  if (FAILED(hr)) DeleteFileW(to);
  return hr;
}

}  // namespace

// Zero when it worked, and otherwise what Windows says went wrong.
extern "C" __declspec(dllexport) int32_t MarmeladeDecodeAudio(
    const wchar_t* from, const wchar_t* to) {
  const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  HRESULT hr = MFStartup(MF_VERSION, MFSTARTUP_LITE);
  if (SUCCEEDED(hr)) {
    hr = Decode(from, to);
    MFShutdown();
  }
  if (SUCCEEDED(com)) CoUninitialize();
  return hr;
}
