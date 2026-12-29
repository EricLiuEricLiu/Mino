#import <Foundation/Foundation.h>

NSDictionary *worktreeInventory(void);
void runWorktreeJob(NSDictionary *command, void (^progress)(NSString *),
                    void (^completion)(NSDictionary *inventory, NSDictionary *result, NSString *error));
