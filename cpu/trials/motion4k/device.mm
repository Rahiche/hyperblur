#import <Metal/Metal.h>
#include <stdio.h>
int main(){@autoreleasepool{auto d=MTLCreateSystemDefaultDevice();printf("Metal: %s\n",d?d.name.UTF8String:"unavailable");return !d;}}
