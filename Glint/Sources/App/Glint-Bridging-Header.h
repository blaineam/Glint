#import <IOKit/i2c/IOI2CInterface.h>
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>

// The system's key map ("UserKeyMapping", Apple TN2450; what `hidutil property` reads and sets).

static inline CFTypeRef _Nullable GlintCopyKeyMap(void) CF_RETURNS_RETAINED {
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault);
    if (!client) return NULL;
    CFTypeRef value = IOHIDEventSystemClientCopyProperty(client, CFSTR("UserKeyMapping"));
    CFRelease(client);
    return value;
}

static inline bool GlintSetKeyMap(CFArrayRef _Nonnull map) {
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault);
    if (!client) return false;
    bool done = IOHIDEventSystemClientSetProperty(client, CFSTR("UserKeyMapping"), map);
    // Each device keeps its own copy, and that is the one that counts: check every one.
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    for (CFIndex i = 0; services && i < CFArrayGetCount(services); i++) {
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
        CFTypeRef current = IOHIDServiceClientCopyProperty(service, CFSTR("UserKeyMapping"));
        if (current && !CFEqual(current, map)) IOHIDServiceClientSetProperty(service, CFSTR("UserKeyMapping"), map);
        if (current) CFRelease(current);
    }
    if (services) CFRelease(services);
    CFRelease(client);
    return done;
}

/// Registry IDs of the connected keyboards and media-key devices.
static inline CFArrayRef _Nonnull GlintCopyKeyboardIDs(void) CF_RETURNS_RETAINED {
    CFMutableArrayRef ids = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault);
    if (!client) return ids;
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    for (CFIndex i = 0; services && i < CFArrayGetCount(services); i++) {
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
        CFTypeRef identifier = IOHIDServiceClientGetRegistryID(service);
        if (identifier && (IOHIDServiceClientConformsTo(service, 0x01, 0x06) || IOHIDServiceClientConformsTo(service, 0x0C, 0x01)))
            CFArrayAppendValue(ids, identifier);
    }
    if (services) CFRelease(services);
    CFRelease(client);
    return ids;
}
